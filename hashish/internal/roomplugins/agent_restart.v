module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import json2

fn control_waiting() ControlResult {
	return ControlResult{'waiting', '{}', ['Waiting for the new server to confirm this restart.']}
}

fn control_restarted() ControlResult {
	return ControlResult{'ok', '{"restarted":true}', ['The server restarted. Your run continues.']}
}

fn (a AgentAction) start_restart() !ControlResult {
	check := a.read('startCheck', '{}') or { return control_interrupted() }
	kind := source_kind(check)
	supervised := source_flag(check, 'supervised')
	problems := control_lines(check, 'problems')
	ready := kind == 'ready' && check.as_map().len == 2
	if !contracts.panel_prepare(a.live(), supervised, ready, problems.len, false) {
		a.finish(1, 2) or { return control_interrupted() }
		if !supervised {
			return control_problem('This server runs without a supervisor. Ask a person to restart it.')
		}
		if kind in ['policy', 'unbuilt'] && problems.len > 0 {
			return control_problem('Restart refused. The server is still running.\n' + problems.join('\n'))
		}
		return control_problem('The server could not verify a safe restart.')
	}
	// Persist intent before the callback. Even if the callback loses its
	// reply or kills this worker, the next call can only ask for evidence.
	a.finish(1, 4) or { return control_interrupted() }
	a.exchange('restart', '{}') or {
		if !a.live() { return control_interrupted() }
		return control_waiting()
	}
	return control_waiting()
}

fn (a AgentAction) resume_restart(prior AgentReceipt) !ControlResult {
	started := a.agent.worker.started
	match contracts.plugin_agent_restart(prior.origin, started, prior.sent, a.agent.runtime.clock()) {
		0 { return control_waiting() }
		1 {}
		2 {
			a.finish(4, 6) or { return control_interrupted() }
			return control_problem('The server did not confirm a restart within 2 minutes. Ask a person to check it.')
		}
		else { return error(agent_control_denied) }
	}
	receipt := a.read('howStarted', model.encode({
		'from': json2.Any(prior.origin)
	})) or { return control_interrupted() }
	origin := source_value(receipt, 'from')
	epoch := source_value(receipt, 'started')
	same := source_text(receipt, 'receipt') == a.digest
	if !source_uint(origin) || !source_uint(epoch)
		|| !contracts.plugin_agent_confirm(a.live(), prior.phase == 4, same, prior.origin,
			origin.i64(), started, epoch.i64()) {
		return control_interrupted()
	}
	text := restarted_text(json2.Any({
		'failed': source_value(receipt, 'failedStarts')
		'log':    source_value(receipt, 'log')
	})) or { return control_interrupted() }
	a.finish(4, 5) or { return control_interrupted() }
	if !a.live() { return control_interrupted() }
	return ControlResult{'ok', '{"restarted":true}', [text]}
}
