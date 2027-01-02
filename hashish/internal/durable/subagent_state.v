module durable

// One Chord revision includes a child's transition and every report it
// creates. Recovery replays only this reducer, never an effectful callback.
import hashish.internal.contracts
import hashish.internal.model
import json2

struct SubEvent {
	op       string
	request  string
	id       int
	sender   int
	name     string
	text     string
	model    string
	inherit  bool
	tools    []string
	wait     bool
	once     bool
	archive  bool
	person   bool
	run      i64
	phase    int
	observed []int
	prior    string
	// Omit this field for legacy journals and explicitly selected models.
	captured string @[omitempty]
	reply_schema string @[omitempty]
}

fn (e SubEvent) request_digest() string {
	// The caller did not supply the host's resolution. Retrying the same
	// request after a model change must find the original receipt.
	return model.sha(json2.encode(SubEvent{...e, captured: ''}))
}

fn (e SubEvent) selected_model(host SubagentHost) !string {
	choice := if e.model != '' { e.model } else if e.captured != '' {
		e.captured
	} else {
		host.models[0]
	}
	if contracts.sub_model_choice(e.model != '', e.captured != '', choice in host.models) == 0 {
		return error(sub_unavailable)
	}
	return choice
}

struct SubChild {
mut:
	scope    SubScope
	history  []SubScope
	sources  []int
	fork     string
	turn     TurnState
	once     bool
	archived bool
	activity int
	last     SubagentResult
	waiting  string
	reminder string
}

fn (child SubChild) view() SubagentView {
	state := if child.turn.run != 0 { 'working' } else { child.last.state }
	mut tools := sub_tools(child.scope.tools)
	if child.scope.reply != none { tools << 'reply' }
	return SubagentView{child.scope.address, state, tools, child.archived, child.activity}
}

fn (child SubChild) answer() SubagentResult {
	if child.turn.run != 0 { return SubagentResult{agent: child.scope.address, state: 'working'} }
	return child.last
}

struct SubInput {
	from int
	wait bool
}

struct SubReceipt {
	fingerprint string
	id          int
}

struct SubState {
mut:
	rev      int
	children []SubChild
	receipts map[string]SubReceipt
	inputs   map[string]SubInput
	results  map[string]SubagentResult
	reports  []SubagentReport
	acked    map[string]bool
}

fn (s SubState) get(id int) !SubChild {
	if id <= 0 || id > s.children.len { return error(sub_unavailable) }
	return s.children[id - 1]
}

fn (s SubState) find(name string) int {
	mut fallback := 0
	for child in s.children {
		if child.scope.address.name != name { continue }
		if !child.archived || fallback == 0 { fallback = child.scope.address.id }
	}
	return fallback
}

fn (s SubState) check(b SubBinding, id int) bool {
	mut remaining_ids := [id]
	mut seen := map[int]bool{}
	for remaining_ids.len > 0 {
		next := remaining_ids.pop()
		if next == 0 || next in seen { continue }
		child := s.get(next) or { return false }
		seen[next] = true
		if !b.current(child.scope) { return false }
		if child.fork != '' && !b.allowed(child.scope.address, 'fork', child.fork) { return false }
		for grant in child.history {
			if !b.current(grant) { return false }
		}
		remaining_ids << child.sources
	}
	return true
}

fn (mut ch SubChild) remember(ids []int) {
	mut sources := ch.sources.clone()
	for id in ids {
		if id > 0 && id != ch.scope.address.id && id !in sources { sources << id }
	}
	ch.sources = sources
}

fn (mut s SubState) report(sender SubagentAddress, to int, state string, text string) {
	s.reports << SubagentReport{'report.' + s.rev.str() + '.' + s.reports.len.str(), sender, to, state, text}
}

// Settle all submissions placed in this run. Only a single report goes
// to each sender, even if the same sender steered the run repeatedly.
fn (mut s SubState) settle(mut ch SubChild, binding TurnBindings, quiet bool, failed bool) ! {
	mut waited := map[int]bool{}
	mut sent := map[int]bool{}
	mut completed := []string{}
	for input in ch.turn.requests {
		if input.key in s.results || (input.answer == 0 && input.reason == '') { continue }
		if ch.reminder != '' && input.key == ch.waiting { continue }
		carrier := s.inputs[input.key] or { return error(sub_unavailable) }
		completed << input.key
		if carrier.wait { waited[carrier.from] = true }
	}
	for key in completed {
		carrier := s.inputs[key]!
		if key == ch.waiting || key == ch.reminder {
			s.finish_wait(mut ch, binding, key)!
			continue
		}
		s.results[key] = ch.last
		if contracts.sub_report(true, carrier.from in waited, quiet, failed, carrier.from in sent) {
			state := if ch.last.state == 'idle' { 'answered' } else { ch.last.state }
			s.report(ch.last.agent, carrier.from, state, ch.last.text)
			sent[carrier.from] = true
		}
	}
	ch.archived = contracts.sub_archive(ch.archived, false, ch.once, completed.len > 0 && ch.turn.run == 0)
}

fn (mut s SubState) submit(mut ch SubChild, binding TurnBindings, e SubEvent) ! {
	if e.request == '' || e.request in s.inputs { return error(sub_unavailable) }
	ch.turn = binding.reduce(ch.turn, 'submit', {
		'requestId': json2.Any(e.request)
		'content':   e.text
		'mode':      'steer'
	})!.state
	s.inputs[e.request] = SubInput{e.sender, e.wait || e.once}
	ch.remember([e.sender])
}

fn (mut s SubState) apply_event(b SubBinding, e SubEvent) !int {
	if (e.captured != '' && e.op !in ['spawn', 'update']) || (e.person && e.op != 'stop')
		|| (e.op != 'spawn' && (e.reply_schema != '' || e.once)) {
		return error(sub_unavailable)
	}
	if s.rev == 1 {
		if e.op != 'open' || e.text != b.manifest { return error(sub_unavailable) }
		return 0
	}
	if e.sender > 0 {
		source := s.get(e.sender)!
		if source.archived || e.op != 'send' || source.turn.run != e.run || source.turn.phase() != 2
			|| source.turn.assistant != i64(e.phase) {
			return error(sub_unavailable)
		}
	}
	if e.op == 'relay' {
		idx := s.reports.map(it.key).index(e.text)
		if idx < 0 || e.text in s.acked { return error(sub_unavailable) }
		message := s.reports[idx]
		mut dest := s.get(e.id)!
		if message.to != e.id || dest.archived || dest.once { return error(sub_unavailable) }
		s.submit(mut dest, b.child_turn(dest.scope, none)!, SubEvent{
			request: e.request
			text:    message.text
			sender:  message.from.id
			wait:    true
		})!
		dest.activity = s.rev
		s.children[e.id - 1] = dest
		s.acked[e.text] = true
		return e.id
	}
	if e.op == 'ack' {
		idx := s.reports.map(it.key).index(e.text)
		if idx < 0 || s.reports[idx].to != 0 || s.reports[idx].from.id != e.id || e.text in s.acked {
			return error(sub_unavailable)
		}
		s.acked[e.text] = true
		return e.id
	}
	if e.op == 'spawn' {
		model_id := e.selected_model(b.host)!
		holder := s.find(e.name)
		if !contracts.sub_register(sub_name(e.name), e.name == 'main',
			holder > 0 && !s.children[holder - 1].archived, model_id in b.host.models, s.children.len) {
			return error(sub_unavailable)
		}
		id := s.children.len + 1
		scope := b.scope(SubagentAddress{id, e.name, model_id}, e.inherit, e.tools)!.with_reply(e)!
		mut ch := SubChild{ scope: scope, turn: TurnState{ queue: inbox_snapshot(1, [])! }, once: e.once, activity: s.rev }
		if scope.reply != none { ch.waiting = e.request }
		if e.prior != '' {
			ch.turn.messages = sub_prior(e.prior, scope)!
			ch.fork = model.sha(e.prior)
		}
		s.submit(mut ch, b.child_turn(scope, none)!, e)!
		s.children << ch
		return id
	}
	if e.op == 'send' && e.id == 0 {
		if contracts.sub_route(e.sender == 0, true, false, e.wait, false, false) != 1 || !turn_text(e.text) {
			return error(sub_unavailable)
		}
		s.report(s.get(e.sender)!.scope.address, 0, 'message', e.text)
		return e.sender
	}
	mut ch := s.get(e.id)!
	address := ch.scope.address
	binding := b.child_turn(ch.scope, none)!
	match e.op {
		'send' {
			route := contracts.sub_route(e.sender == 0, false, e.sender == e.id, e.wait, ch.archived, e.sender == 0)
			if route !in [2, 3] || (ch.once && !ch.archived) { return error(sub_unavailable) }
			if route == 3 {
				if s.find(address.name) != e.id { return error(sub_unavailable) }
				ch.archived = false
				ch.once = false
			}
			s.submit(mut ch, binding, e)!
		}
		'update' {
			if ch.turn.run != 0 || ch.archived || ch.history.len >= 32 {
				return error(sub_unavailable)
			}
			model_id := e.selected_model(b.host)!
			ch.history = ch.history.clone()
			ch.history << ch.scope
			selected := b.scope(SubagentAddress{ ...address, model: model_id }, e.inherit, e.tools)!
			ch.scope = SubScope{...selected, reply: ch.scope.reply}
			// A schema keeps the reply slot reserved for the child's lifetime.
			// Never publish a configuration that cannot issue its next turn.
			b.child_turn(ch.scope, none)!
		}
		'stop', 'failure' {
			failed := e.op == 'failure'
			if failed && (e.run <= 0 || e.run != ch.turn.run || e.phase != ch.turn.phase()) {
				return error(sub_unavailable)
			}
			if ch.turn.run > 0 {
				ch.turn = binding.reduce(ch.turn, 'abort', ch.turn.run)!.state
				ch.last = if failed {
					SubagentResult{agent: address, state: 'failed', text: 'Failed: model_error.'}
				} else {
					SubagentResult{agent: address, state: 'stopped', text: 'The user stopped this subagent.'}
				}
				s.settle(mut ch, binding, !failed && !e.person, failed)!
			}
			ch.archived = contracts.sub_archive(ch.archived, e.archive, false, false)
		}
		'model', 'tools' {
			if !contracts.sub_publish(true, ch.archived, e.run, ch.turn.run, e.phase, ch.turn.phase(),
				address.model == e.model) {
				return error(sub_unavailable)
			}
			for id in e.observed { s.get(id)! }
			ch.remember(e.observed)
			value := model.parse_json(e.text)!
			draft := binding.reduce(ch.turn, e.op, value)!
			ch.turn = draft.state
			if draft.reply != '' || (e.op == 'model' && 'answer' in value.as_map()) {
				text := if draft.reply != '' { sub_no_closing } else { model.str_field(value.as_map(), 'answer') }
				ch.last = SubagentResult{agent: address, state: 'idle', text: text, reply: draft.reply}
				s.settle(mut ch, binding, false, false)!
			}
		}
		else { return error(sub_unavailable) }
	}
	ch.activity = s.rev
	s.children[e.id - 1] = ch
	return e.id
}

// Stage on distinct slices. No failed authorization or disk write can
// mutate a published transcript, receipt or delivery marker.
fn (s SubState) reduce(b SubBinding, e SubEvent) !(SubState, int) {
	if s.rev >= 4096 { return error(sub_unavailable) }
	mut next := SubState{
		rev:      s.rev + 1
		children: s.children.clone()
		receipts: s.receipts.clone()
		inputs:   s.inputs.clone()
		results:  s.results.clone()
		reports:  s.reports.clone()
		acked:    s.acked.clone()
	}
	id := next.apply_event(b, e)!
	if e.request != '' {
		if !task_label(e.request) || e.request in s.receipts { return error(sub_unavailable) }
		next.receipts[e.request] = SubReceipt{e.request_digest(), id}
	}
	return next, id
}
