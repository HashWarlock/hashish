module hashish

import hashish.internal.contracts
import json2
import rand
import time

fn valid_principal(user string) bool {
	return user.len == 71 && user.starts_with('sha256:') && user[7..].bytes().all(it.is_hex_digit())
		&& user == user.to_lower()
}

struct UserAccess {
	audit         bool
	workflow_only bool
}

fn (h Harness) grants(user string, actor string) !UserAccess {
	binding := registry_entries(h.registry, 'principals')[user] or {
		return error('Authenticated user is not assigned to this product')
	}
	if actor !in string_list(binding.as_map(), 'agents') {
		return error('Agent not granted to this user')
	}
	return UserAccess{field(binding.as_map(), 'audit').bool(), field(binding.as_map(), 'workflowOnly').bool()}
}

fn (id Identity) principal() !string {
	if catalog_blank(id.issuer) || catalog_blank(id.subject) {
		return error('Missing verified user identity')
	}
	return digest(strings_any([id.issuer, id.subject]))
}

// Use fixed action labels or approved registry names only. Never put an
// untrusted name, input, tool result, token or error message in an event.
struct RunTrace {
	root string
	id   string
	user string
}

fn (t RunTrace) event(agent string, action string, node string, outcome string, timer time.StopWatch) ! {
	audit_event(t.root, AuditEvent{
		trace:       t.id
		user:        t.user
		agent:       agent
		action:      action
		node:        node
		outcome:     outcome
		duration_ms: if outcome == 'started' { i64(0) } else { timer.elapsed().milliseconds() }
	}) or {
		return error('Audit write failed for trace ${t.id}. Check activity before retrying any change.')
	}
}

pub fn authentication(root string, command string) !json2.Any {
	if command !in ['login', 'whoami', 'logout'] { return error('Unknown authentication command') }
	timer := time.new_stopwatch()
	trace := RunTrace{root, rand.uuid_v4(), 'anonymous'}
	action := 'auth.' + command
	if command == 'logout' {
		// A revoked session or unavailable identity service must never block local deletion.
		user := if identity := oauth_identity() {
			identity.principal() or { 'anonymous' }
		} else {
			'anonymous'
		}
		t := RunTrace{ ...trace, user: user }
		oauth_logout() or {
			t.event('', action, '', 'failure', timer)!
			return err
		}
		t.event('', action, '', 'success', timer)!
		return {
			'signedOut': json2.Any(true)
		}
	}
	trace.event('', action, '', 'started', timer)!
	identify := if command == 'login' { oauth_login } else { oauth_identity }
	identity := identify() or {
		trace.event('', action, '', 'failure', timer)!
		return err
	}
	user := identity.principal()!
	t := RunTrace{ ...trace, user: user }
	t.event('', action, '', 'success', timer)!
	return {
		'user': json2.Any(user)
	}
}

struct Operation {
	action       string
	request      map[string]json2.Any
	path         string
	filter_user  string
	filter_trace string
	limit        int
}

// The authenticated subject and the agent have independent trust sources.
// Recheck both on every request, even on a long-lived stdio connection.
fn (host Host) call(root string, op Operation) !json2.Any {
	timer := time.new_stopwatch()
	anon := RunTrace{root, rand.uuid_v4(), 'anonymous'}
	identity := host.identify() or {
		anon.event('', op.action, '', 'denied', timer)!
		return err
	}
	user := identity.principal() or {
		anon.event('', op.action, '', 'denied', timer)!
		return err
	}
	t := RunTrace{ ...anon, user: user }
	if host.user != '' && user != host.user {
		t.event('', op.action, '', 'denied', timer)!
		return error('Signed-in user changed. Restart the harness session.')
	}
	h := host.open(root, op.action.starts_with('mcp.')) or {
		t.event('', op.action, '', 'denied', timer)!
		return err
	}
	access := h.grants(user, host.actor) or {
		t.event(host.actor, op.action, '', 'denied', timer)!
		return err
	}
	mut scoped := op
	if op.action == 'cli.activity' {
		allowed, use_filter := contracts.activity_scope(access.audit, op.filter_user, op.filter_user == user)
		if !allowed {
			t.event(host.actor, op.action, '', 'denied', timer)!
			return error('Audit permission required to read another user’s events')
		}
		if !use_filter {
			scoped = Operation{ ...op, filter_user: user }
		}
	}
	t.event(host.actor, op.action, '', 'started', timer)!
	session := Host{ ...host, user: user }
	result := h.dispatch(session, scoped, t, access) or {
		t.event(host.actor, op.action, '', 'failure', timer)!
		return error('${err.msg()} (trace ${t.id})')
	}
	t.event(host.actor, op.action, '', 'success', timer)!
	return result
}

fn (h Harness) dispatch(host Host, op Operation, trace RunTrace, access UserAccess) !json2.Any {
	match op.action {
		'mcp.connect' { return json2.Any(host.user) }
		'cli.activity' {
			return audit_report(h.root, op.filter_user, op.filter_trace, op.limit)!
		}
		'mcp.list', 'cli.skills' { return h.discovery(host.actor, access.workflow_only) }
		'mcp.call', 'cli.run' {}
		else { return error('Unknown operation') }
	}
	request := if op.path != '' { read_object(op.path)! } else { op.request }
	valid, workflow, direct := contracts.execution_routes(request.len, field(request, 'args') is map[string]json2.Any,
		str_field(request, 'workflow') != '', str_field(request, 'skill') != '', access.workflow_only)
	if !valid {
		return error('Expected a registered skill or workflow and an args object')
	}
	args := field(request, 'args').as_map()
	if workflow {
		return h.run_workflow(host, str_field(request, 'workflow'), args, trace)!
	}
	name := str_field(request, 'skill')
	timer := time.new_stopwatch()
	action := if name in h.broker.skills { 'skill.' + name } else { 'skill.unknown' }
	if !direct {
		trace.event(host.actor, action, '', 'denied', timer)!
		return error('This user can only run approved workflows')
	}
	h.broker.authorize(host.actor, name) or {
		trace.event(host.actor, action, '', 'denied', timer)!
		return err
	}
	trace.event(host.actor, action, '', 'started', timer)!
	result := h.invoke(host, name, args) or {
		trace.event(host.actor, action, '', 'failure', timer)!
		return err
	}
	trace.event(host.actor, action, '', 'success', timer)!
	return result
}
