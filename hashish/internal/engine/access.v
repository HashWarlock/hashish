module engine

import hashish.internal.auth { oauth_identity, oauth_login, oauth_logout }
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.keystore
import hashish.internal.model { LayoutConflict, field, registry_entries, str_field, string_list }
import hashish.internal.storage { object_from }
import hashish.internal.telemetry { RunTrace, audit_report, metrics }
import json2
import os
import rand
import time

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

// Keystore maintenance belongs to the local OS user. It does not depend
// on the product providing an available OAuth issuer or grant.
pub fn credential(root string, action string, service string) !json2.Any {
	if !contracts.credential_command(service, action) { return error('Invalid credential operation') }
	timer := time.new_stopwatch()
	trace := RunTrace{root, rand.uuid_v4(), 'anonymous'}
	label := 'auth.credential.' + action + '.' + service
	trace.event('', label, '', 'started', timer)!
	keystore.manage(service, action) or {
		trace.event('', label, '', 'failure', timer)!
		return err
	}
	trace.event('', label, '', 'success', timer)!
	return { 'service': json2.Any(service), 'action': json2.Any(action) }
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
	ambiguous_consent bool
}

// Read each request once. Generic CLI and MCP requests use a skill alias.
// Apply the consent check only after authorization identifies the route.
fn invocation_request(op Operation) !(map[string]json2.Any, bool) {
	bare := op.action == 'vroom.cli'
	if op.path == '' {
		if bare { return field(op.request, 'args').as_map(), false }
		return op.request, op.ambiguous_consent
	}
	raw := os.read_file(op.path)!
	request := object_from(raw, op.path)!
	args := if bare { request } else { field(request, 'args').as_map() }
	return request, !model.valid_read_consent(raw, request, args)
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
	admission := time.new_stopwatch()
	h := approved_harness(root, host.path, host.actor, host.approval, op.action.starts_with('mcp.')) or {
		t.event('', 'broker.admission', '', 'denied', admission)!
		t.event('', op.action, '', 'denied', timer)!
		return err
	}
	access := h.grants(user, host.actor) or {
		t.event(host.actor, 'broker.admission', '', 'denied', admission)!
		t.event(host.actor, op.action, '', 'denied', timer)!
		return err
	}
	t.event(host.actor, 'broker.admission', '', 'success', admission)!
	mut scoped := op
	if op.action in ['cli.activity', 'cli.telemetry'] {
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
	session := Host{ ...host, user: user, trace: t }
	result := h.dispatch(session, scoped, access) or {
		t.event(host.actor, op.action, '', 'failure', timer)!
		if op.action == 'map.write' && err is LayoutConflict { return err }
		return error('${err.msg()} (trace ${t.id})')
	}
	// A watcher needs the failure result to select its retry interval.
	// The audit trail must still distinguish a suspension from success.
	if op.action == 'access.radius-sync' && !field(result.as_map(), 'active').bool() {
		t.event(host.actor, op.action, '', 'failure', timer)!
	} else {
		t.event(host.actor, op.action, '', 'success', timer)!
	}
	return result
}

// Grant management needs the product registry to check both parties. All
// execution and discovery receive only the signed-in principal's broker.
fn (h Harness) dispatch(host Host, op Operation, access UserAccess) !json2.Any {
	if op.action in ['access.radius-sync', 'access.radius-show', 'access.radius-disconnect',
		'access.radius-grant', 'access.radius-revoke'] {
		return h.roster_request(host, op, access)!
	}
	if op.action in ['access.show', 'access.grant', 'access.revoke', 'access.invite', 'access.accept', 'access.withdraw'] {
		return h.access_request(host, op, access)!
	}
	scoped := h.for_principal(host.user)!
	return scoped.dispatch_scoped(host, op, access)!
}

fn (h Harness) dispatch_scoped(host Host, op Operation, access UserAccess) !json2.Any {
	trace := host.trace
	match op.action {
		'vroom.backup', 'vroom.restore' { return h.workspace_copy(host, op, access)! }
		'map.pair.issue', 'map.pair.redeem', 'map.pair.check', 'map.pair.revoke',
		'map.connect', 'map.read', 'map.write', 'map.context', 'map.layout.check', 'map.vroom.seen', 'map.vroom.upload',
		'map.dashboard.card', 'map.dashboard.read', 'map.dashboard.save',
		'map.preferences.read', 'map.preferences.save',
		'map.plugins.read', 'map.plugins.preview', 'map.plugins.save' {
			return h.map_request(host, op, access)!
		}
		'vroom.page.check' {
			if h.broker.product_id != str_field(op.request, 'product')
				|| 'vroom.write' !in h.map_skills(host.actor, access.workflow_only) {
				return error('Product page unavailable')
			}
			return json2.Any(true)
		}
		'vroom.route' {
			if h.broker.product_id != str_field(op.request, 'product')
				|| 'vroom.read' !in h.map_skills(host.actor, access.workflow_only) {
				return error('Vroom route unavailable')
			}
			return json2.Any(true)
		}
		'vroom.link' { return h.link_read(host, access, op.request)! }
		'vroom.resolve' { return h.resolve_batch(host, access, op)! }
		'vroom.view' {
			room := str_field(op.request, 'room')
			if str_field(op.request, 'product') != h.broker.product_id
				|| 'vroom.run' !in h.map_skills(host.actor, access.workflow_only)
				|| !durable.room_open(h.root, h.broker.product_id, room)! {
				return error('Vroom view unavailable')
			}
			return json2.Any(true)
		}
		'vroom.admit' {
			if str_field(op.request, 'product') != h.broker.product_id
				|| 'vroom.run' !in h.map_skills(host.actor, access.workflow_only) {
				return error('Vroom supervisor access denied')
			}
			return json2.Any(true)
		}
		'vroom.reconcile' {
			product := h.broker.product_id
			skills := h.map_skills(host.actor, access.workflow_only)
			if str_field(op.request, 'product') != product || 'vroom.run' !in skills
				|| 'vroom.generate' !in skills {
				return error('Vroom cleanup unavailable')
			}
			room := str_field(op.request, 'room')
			if !durable.reconcile_cancel(h.root, product, host.actor + '@' + host.user, h.broker.pin,
				room, str_field(op.request, 'taskId'), h.generation_hooks(host, room))! {
				return error('Vroom cleanup not acknowledged')
			}
			return json2.Any(true)
		}
		'vroom.scan' {
			if str_field(op.request, 'product') != h.broker.product_id { return error('Vroom worker product changed') }
			return h.pending_turns(host, access, str_field(op.request, 'room'))!
		}
		'vroom.checkout' { return h.checkout(host, access, field(op.request, 'args').as_map())! }
		'vroom.cli' {
			if 'product' in op.request && str_field(op.request, 'product') != h.broker.product_id {
				return error('Vroom worker product changed')
			}
			skills := h.map_skills(host.actor, access.workflow_only)
			tool := str_field(op.request, 'tool')
			name := skills[tool] or { return error('Vroom access denied') }
			if !tool.starts_with('vroom.') { return error('Unknown Vroom command') }
			args, ambiguous := invocation_request(op)!
			if tool in ['vroom.generate', 'vroom.write', 'vroom.context'] && ambiguous { return error('Ambiguous catalog read consent') }
			if tool == 'vroom.read' && op.path != '' && 'entries' !in args {
				return error('Expected an entries query')
			}
			result := h.invoke(host, name, args)!
			// Like a message page, a directory scan can outlive a sign-in or grant.
			if tool == 'vroom.read' && args.len == 0 {
				h.recheck_room_read(host)!
			}
			return result
		}
		'mcp.connect' { return json2.Any(host.user) }
		'cli.telemetry' { return metrics(h.root, op.filter_user, op.filter_trace)! }
		'cli.activity' {
			return audit_report(h.root, op.filter_user, op.filter_trace, op.limit)!
		}
		'mcp.list', 'cli.skills' { return h.discovery(host.actor, access.workflow_only) }
		'mcp.call', 'cli.run' {}
		else { return error('Unknown operation') }
	}
	request, ambiguous := invocation_request(op)!
	valid, workflow, direct := contracts.execution_routes(request.len, field(request, 'args') is map[string]json2.Any,
		str_field(request, 'workflow') != '', str_field(request, 'skill') != '', access.workflow_only)
	if !valid {
		return error('Expected a registered skill or workflow and an args object')
	}
	args := field(request, 'args').as_map()
	if workflow {
		return h.run_workflow(host, str_field(request, 'workflow'), args)!
	}
	name := str_field(request, 'skill')
	timer := time.new_stopwatch()
	action := if name in h.broker.skills { 'skill.' + name } else { 'skill.unknown' }
	if !direct {
		trace.event(host.actor, action, '', 'denied', timer)!
		return error('This user can only run approved workflows')
	}
	skill := h.broker.authorize(host.actor, name) or {
		trace.event(host.actor, action, '', 'denied', timer)!
		return err
	}
	if ambiguous && (skill.steps == ['vroom.generate'] || skill.steps == ['vroom.write'] || skill.steps == ['vroom.context']) {
		trace.event(host.actor, action, '', 'denied', timer)!
		return error('Ambiguous catalog read consent')
	}
	trace.event(host.actor, action, '', 'started', timer)!
	result := h.invoke(host, name, args) or {
		trace.event(host.actor, action, '', 'failure', timer)!
		return err
	}
	trace.event(host.actor, action, '', 'success', timer)!
	return result
}
