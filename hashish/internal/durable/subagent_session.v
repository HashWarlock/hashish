module durable

import hashish.internal.contracts
import hashish.internal.model
import json2

// Public calls are made by the trusted parent host. A child gets only
// the scoped tools of its own turn and cannot supply a sender identity.
fn (s Subagents) command(e SubEvent) !SubagentView {
	if !task_label(e.request) || e.request.starts_with('internal.') {
		return error(sub_unavailable)
	}
	mut r := s.owner
	mut captured := ''
	if e.op in ['spawn', 'update'] && e.model == '' {
		if choose := r.binding.host.current_model {
			r.gate.lock()
			active := r.active()
			known := e.request in r.state.receipts
			r.gate.unlock()
			if !active { return error(sub_unavailable) }
			if !known {
				captured = choose() or { return error(sub_unavailable) }
				if captured !in r.binding.host.models { return error(sub_unavailable) }
			}
		}
	}
	r.gate.lock()
	defer { r.gate.unlock() }
	id := r.publish(SubEvent{...e, captured: captured})!
	return r.state.get(id)!.view()
}

pub fn (s Subagents) spawn_child(request string, options SubagentOptions) !SubagentView {
	return s.spawn_with_history(request, options, '')!
}

fn (s Subagents) spawn_with_history(request string, options SubagentOptions, prior string) !SubagentView {
	mut rule := ''
	if raw := options.schema { rule = sub_reply_definition(raw) or { return error(sub_unavailable) } }
	return s.command(SubEvent{
		op:      'spawn'
		request: request
		name:    options.name
		text:    options.task
		prior:   prior
		model:   options.model
		inherit: options.tools == none
		tools:   options.tools or { []string{} }
		wait:    options.wait
		once:    options.once
		reply_schema: rule
	})!
}

pub fn (s Subagents) send(request string, id int, text string, wait bool) !SubagentView {
	return s.command(SubEvent{ op: 'send', request: request, id: id, text: text, wait: wait })!
}

// Replace the complete configuration while idle. An empty model selects
// the host's default. An absent allowlist inherits all eligible tools.
pub fn (s Subagents) update(request string, id int, model_id string, tools ?[]string) !SubagentView {
	return s.command(SubEvent{
		op:      'update'
		request: request
		id:      id
		model:   model_id
		inherit: tools == none
		tools:   tools or { []string{} }
	})!
}

pub fn (s Subagents) stop(request string, id int, archive bool) !SubagentView {
	return s.command(SubEvent{ op: 'stop', request: request, id: id, archive: archive })!
}

pub fn (s Subagents) user_stop(request string, id int, archive bool) !SubagentView {
	return s.command(SubEvent{ op: 'stop', request: request, id: id, archive: archive, person: true })!
}

pub fn (s Subagents) list(archived bool) ![]SubagentView {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	if !r.access(r.state, 0, 'list', '') { return error(sub_unavailable) }
	mut rows := []SubagentView{}
	for child in r.state.children {
		if (!child.archived || archived) && r.access(r.state, child.scope.address.id, 'list', '') {
			rows << child.view()
		}
	}
	return sub_order(mut rows)
}

fn sub_order(mut rows []SubagentView) []SubagentView {
	rows.sort(a.last_activity > b.last_activity)
	mut active := rows.filter(it.state == 'working')
	active << rows.filter(it.state != 'working')
	return active
}

pub fn (s Subagents) answer(id int) !SubagentResult {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	if !r.access(r.state, id, 'answer', '') { return error(sub_unavailable) }
	return r.state.get(id)!.answer()
}

// Results stay bound to the original request, including across name reuse.
pub fn (s Subagents) result(request string) !SubagentResult {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	rc := r.state.receipts[request] or { return error(sub_unavailable) }
	if request !in r.state.inputs || request.starts_with('internal.')
		|| !r.access(r.state, rc.id, 'result', request) {
		return error(sub_unavailable)
	}
	if result := r.state.results[request] { return result }
	return SubagentResult{agent: r.state.get(rc.id)!.scope.address, state: 'working'}
}

// A waiting host chooses its own deadline. Exceeding the step budget
// leaves the last committed state resumable with the same request id.
pub fn (s Subagents) run(request string, steps int) !SubagentResult {
	if steps !in 1 .. 257 { return error(sub_unavailable) }
	mut result := s.result(request)!
	for _ in 0 .. steps {
		if result.state != 'working' { break }
		s.step(result.agent.id)!
		result = s.result(request)!
	}
	return result
}

fn (r &SubRunner) ready(report SubagentReport) bool {
	return r.access(r.state, report.from.id, 'report', report.to.str())
		&& (report.to == 0 || r.access(r.state, report.to, 'receive', report.from.id.str()))
}

pub fn (s Subagents) pending() ![]SubagentReport {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	if !r.access(r.state, 0, 'reports', '') { return error(sub_unavailable) }
	mut out := []SubagentReport{}
	for report in r.state.reports {
		if report.key !in r.state.acked && r.ready(report) { out << report }
	}
	return out
}

// An acknowledgement is separate from a receiver's idempotent admission.
// Use the supplied key as the destination's durable deduplication key.
pub fn (s Subagents) acknowledge(key string) ! {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	idx := r.state.reports.map(it.key).index(key)
	if idx < 0 { return error(sub_unavailable) }
	row := r.state.reports[idx]
	step := contracts.sub_ack(true, row.to == 0, r.ready(row), key in r.state.acked)
	if step == 0 { return error(sub_unavailable) }
	if step == 2 { r.publish(SubEvent{ op: 'ack', id: row.from.id, text: key })! }
}

// A sibling's report is submitted and acknowledged in one transaction.
pub fn (s Subagents) relay(key string) ! {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	idx := r.state.reports.map(it.key).index(key)
	if idx < 0 { return error(sub_unavailable) }
	row := r.state.reports[idx]
	step := contracts.sub_ack(true, row.to > 0, r.ready(row), key in r.state.acked)
	if step == 0 { return error(sub_unavailable) }
	if step == 2 {
		r.publish(SubEvent{ op: 'relay', request: 'internal.' + key, id: row.to, text: key })!
	}
}

pub fn (s Subagents) deliver(key string, parent TurnSession) ! {
	mut r := s.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	idx := r.state.reports.map(it.key).index(key)
	if idx < 0 { return error(sub_unavailable) }
	row := r.state.reports[idx]
	decision := contracts.sub_ack(true, row.to == 0, r.ready(row), key in r.state.acked)
	if decision == 0 { return error(sub_unavailable) }
	if decision == 1 { return }
	if !parent.review_target(r.root, r.binding.host.product, r.binding.host.room) {
		return error(sub_unavailable)
	}
	delivery := model.sha(r.binding.manifest + '/' + key)
	content := model.encode({
		'sender':       json2.Any(row.from.name)
		'conversation': row.from.id
		'outcome':      row.state
		'text':         row.text
	})
	parent.admit_checked('input', delivery, content, 'steer', '', fn [r, row] () bool {
		return r.ready(row)
	}) or { return error(sub_unavailable) }
	r.publish(SubEvent{ op: 'ack', id: row.from.id, text: key })!
}
