module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import json2
import os

const agent_control_denied = 'Plugin control unavailable'
const agent_control_invalid = 'Invalid plugin tool call'
const agent_control_work = "These tools need Work on This device for the session's agents."
const agent_control_scope = "Restart is for the session's top-level conversations, not a subagent's."
const agent_control_lost = 'The call was interrupted. Inspect the current state before requesting another change.'

// Never deserialize any of these bindings from model input. The session
// transport supplies the identity, lease, conversation and durable call ID.
pub struct ControlWorker {
pub:
	product   string
	session   string
	principal string
	lease     i64
	started   i64
}

pub struct ControlCheck {
pub:
	worker       ControlWorker
	conversation string
	request      string
	tool         string
}

pub struct ControlGrant {
pub:
	kind       string
	session    string
	principal  string
	lease      i64
	generation i64
	work       bool
	approved   bool
	enabled    bool
	primary    bool
}

pub struct ControlInvocation {
pub:
	check      ControlCheck
	generation i64
	operation  string
	payload    string
	receipt    string
}

// Grant lookup must include actor, tool, conversation, device and product.
// The base rechecks the grant and lease at its own commit boundary. It may
// return only a public projection, never a credential or a raw config file.
pub struct ControlRuntime {
pub:
	clock        fn () i64                      @[required]
	authorize    fn (ControlCheck) ControlGrant @[required]
	base         fn (ControlInvocation) !string @[required]
	review       ?SourceReviewer
	workspace    string
	protected    []string
	catalog_only bool
}

pub struct ControlResult {
pub:
	status string
	body   string
	lines  []string
}

@[noinit]
pub struct AgentControl {
	root    string
	worker  ControlWorker
	runtime ControlRuntime
}

struct AgentAction {
	agent      AgentControl
	check      ControlCheck
	generation i64
	method     string
	payload    string
	scope      string
	digest     string
}

pub fn agent_control(root string, worker ControlWorker, runtime ControlRuntime) !AgentControl {
	if !os.is_abs_path(root) || root != os.norm_path(root) || !os.is_dir(root) || os.is_link(root)
		|| !roomfs.valid_product(worker.product) || !mail_id(worker.session)
		|| !model.valid_principal(worker.principal) || worker.lease <= 0 || worker.started <= 0
		|| worker.started > 9007199254740991 {
		return error(agent_control_denied)
	}
	return AgentControl{root, worker, runtime}
}

fn control_permission(check ControlCheck, grant ControlGrant, generation i64) ! {
	w := check.worker
	bound := contracts.plugin_agent_worker(grant.generation > 0, grant.kind == 'worker',
		grant.principal == w.principal, grant.session == w.session, w.lease, grant.lease)
	restart := check.tool == control_prefix + 'restart'
	if !contracts.plugin_agent_access(bound, grant.work, grant.approved, grant.enabled,
		restart, grant.primary, generation, grant.generation) {
		if bound && generation == grant.generation && grant.approved && grant.enabled {
			if !grant.work { return error(agent_control_work) }
			if restart && !grant.primary { return error(agent_control_scope) }
		}
		return error(agent_control_denied)
	}
}

fn (a AgentAction) live() bool {
	control_permission(a.check, a.agent.runtime.authorize(a.check), a.generation) or { return false }
	return true
}

fn (a AgentAction) exchange(op string, text string) !string {
	if !a.live() { return error(agent_control_denied) }
	reply := a.agent.runtime.base(ControlInvocation{a.check, a.generation, op, text, a.digest}) or {
		return error(agent_control_denied)
	}
	if !a.live() || reply.len > 1048576 { return error(agent_control_denied) }
	return reply
}

fn (a AgentAction) read(op string, text string) !json2.Any {
	return source_body(a.exchange(op, text)!)!
}

fn control_result(value json2.Any, lines []string, failed bool) ControlResult {
	return ControlResult{if failed { 'error' } else { 'ok' }, model.encode(value), lines}
}

fn control_problem(why string) ControlResult {
	return ControlResult{'error', '{}', [why]}
}

fn control_interrupted() ControlResult {
	return ControlResult{'interrupted', '{}', [agent_control_lost]}
}

fn control_replaced() ControlResult {
	return ControlResult{'ok', '{"kind":"replaced"}', [
		'The control object was replaced before the call returned. Check the Plugins page for the rollout record.',
	]}
}

// A read always uses the current grant. A write first claims its ID in a
// private product/session ledger. Only a restart can resume on a new server.
// Lost results are never reconstructed from a later catalog snapshot.
pub fn (agent AgentControl) call(conversation string, request string, tool string, text string) !ControlResult {
	if !mail_id(conversation) || !mail_id(request) || tool !in control_tool_names() {
		return error(agent_control_invalid)
	}
	check := ControlCheck{agent.worker, conversation, request, tool}
	grant := agent.runtime.authorize(check)
	control_permission(check, grant, grant.generation)!
	method := tool[control_prefix.len..]
	args := control_arguments(method, text) or { return error(agent_control_invalid) }
	payload := model.render(args.as_map(), .canonical)
	w := agent.worker
	scope := model.sha(['vroom-agent-control', w.product, w.session, request].join('\x00'))
	digest := model.sha([scope, w.principal, grant.generation.str(), conversation, tool, payload].join('\x00'))
	a := AgentAction{agent, check, grant.generation, method, payload, scope, digest}
	if agent.runtime.catalog_only && method in ['restart', 'apply', 'errors'] {
		return error(agent_control_denied)
	}
	if method in ['config', 'errors', 'list', 'sources'] {
		result := a.execute(args) or { return error(agent_control_denied) }
		if !a.live() { return error(agent_control_denied) }
		return result
	}
	previous := a.claim() or { return error(agent_control_denied) }
	match previous.phase {
		0 {}
		1, 6 { return control_interrupted() }
		2 { return control_problem('This call already ended. Read its recorded result.') }
		3 { return control_replaced() }
		4 { return a.resume_restart(previous)! }
		5 { return control_restarted() }
		else { return error(agent_control_denied) }
	}
	if method == 'restart' { return a.start_restart()! }
	result := a.execute(args) or { control_interrupted() }
	released := method == 'apply' && result.status == 'released'
	phase := contracts.plugin_agent_outcome(a.live(), method == 'apply', released,
		!released && result.status in ['ok', 'error'])
	a.finish(1, phase) or { return control_interrupted() }
	if !a.live() || phase == 6 { return control_interrupted() }
	if phase == 3 { return control_replaced() }
	return result
}
