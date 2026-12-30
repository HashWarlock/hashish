module durable

// Each private turn commit has one display-only event followed by its
// derived records. Live admission and recovery use the same pure reducer.
// Only new slices are changed. The prior snapshot may be in a callback.
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, str_field }
import json2

struct TurnInput {
	id      i64
	key     string
	kind    string = 'input'
	content string
	drawn   bool
	trace   string
	mode    string
	run     i64
	entry   i64
	answer  i64
	reason  string
}

fn (i TurnInput) row() map[string]json2.Any {
	mut data := {
		'id': json2.Any(i.id)
		'conversationId': 1
		'type': i.kind
		'requestId': i.key
		'status': if i.kind == 'write' || i.answer > 0 { 'done' } else if i.run == 0 { 'queued' } else { 'placed' }
	}
	if i.reason != '' {
		data['status'] = 'unanswered'
		data['reason'] = i.reason
	}
	if i.entry > 0 { data['entry'] = i.entry }
	if i.answer > 0 { data['answer'] = i.answer }
	return data
}

fn (i TurnInput) view() json2.Any {
	mut data := i.row()
	if i.run > 0 { data['runId'] = i.run }
	return data
}

struct TurnState {
mut:
	seq       i64 = 2
	next      i64 = 2
	head      i64
	queue     Inbox
	requests  []TurnInput
	run       i64
	messages  []json2.Any
	entries   []json2.Any
	summary   TurnSummary
	finished  []TurnSummary
	checked_run i64
	usage     Usage
	charged   int
	assistant i64
	calls     []TurnCall
	results   []json2.Any
	hook_id   i64
	hook      json2.Any = json2.null
}

fn (s &TurnState) phase() int {
	return contracts.turn_phase(s.run > 0, s.calls.len > 0, s.results.len > 0, s.hook_id > 0)
}

fn (s &TurnState) view() json2.Any {
	mut view := {
		'sequence': json2.Any(s.seq)
		'runId': s.run
		'phase': generation_phases[s.phase()]
		'submissions': s.requests.map(it.view())
	}
	if s.summary.id > 0 {
		view['summary'] = s.summary.view()
		view['summaryUsage'] = {'records':json2.Any(s.charged), 'inputTokens':s.usage.input,
			'outputTokens':s.usage.output}
	}
	return view
}

fn (s &TurnState) admission(open bool, kind string, key string, content string, mode string) !int {
	for index, item in s.requests {
		if item.key != key { continue }
		if contracts.turn_submit(open, true, item.kind == kind && item.content == content && item.mode == mode,
			s.requests.len, s.queue.rows.len) != 1 { return error(turn_invalid) }
		return index
	}
	if contracts.turn_submit(open, false, false, s.requests.len, s.queue.rows.len) != 2
		|| !task_label(key) || encode(content).len > 1024
		|| mode !in ['reject','steer','followUp']
		|| (kind != 'input' && mode != 'reject')
		|| (kind == 'continue' && (content != '' || s.messages.len == 0))
		|| (kind != 'continue' && !turn_text(content)) { return error(turn_invalid) }
	return -1
}

struct TurnDraft {
mut:
	state  TurnState
	writes []json2.Any
}

fn (mut d TurnDraft) emit(kind string, value json2.Any) {
	d.writes << json2.Any({'type': json2.Any(kind), 'value': value})
}

fn (mut d TurnDraft) allocate() i64 {
	id := d.state.next
	d.state.next++
	return id
}

fn (d &TurnDraft) boundary(host TurnHost, at string, first i64, count int) InboxBoundary {
	return InboxBoundary{
		at: at
		now: d.state.seq
		head: d.state.head
		steering_mode: host.steering
		follow_up_mode: host.follow_up
		entry_ids: []i64{len: count, init: first + index}
	}
}

fn (mut d TurnDraft) place(plan InboxPlan) ! {
	if plan.entries.len != plan.users.len { return error(turn_invalid) }
	d.state.queue = plan.remaining
	if plan.users.len > 0 && d.state.run == 0 { d.state.run = plan.users[0] }
	for i, id in plan.users {
		entry := plan.entries[i].as_map()
		if query_id(entry, 'id')! != d.allocate() { return error(turn_invalid) }
		mut found := false
		for j, item in d.state.requests {
			if item.id != id || item.entry != 0 { continue }
			placed := TurnInput{...item, run: d.state.run, entry: d.state.next - 1}
			d.state.requests[j] = placed
			d.emit('submission',placed.row())
			found = true
			break
		}
		if !found { return error(turn_invalid) }
		d.emit('entry',plan.entries[i])
		d.state.entries << plan.entries[i]
		d.state.messages << field(entry, 'model').as_array()
	}
}

fn (mut d TurnDraft) input(host TurnHost, kind string, raw json2.Any) ! {
	if raw !is map[string]json2.Any { return error(turn_invalid) }
	event := raw.as_map()
	query_keys(event, ['requestId','content','mode','trace','drawn'])!
	trace := str_field(event,'trace')
	if 'trace' in event && !turn_trace_id(trace) { return error(turn_invalid) }
	key := str_field(event,'requestId')
	content := str_field(event,'content')
	mode := str_field(event,'mode')
	if field(event,'content') !is string || d.state.admission(true,kind,key,content,mode)! >= 0 {
		return error(turn_invalid)
	}
	id := d.allocate()
	mut proposal := {'type':json2.Any(kind),'requestId':key}
	drawn := 'drawn' in event
	if drawn {
		raw_draft := field(event,'drawn')
		draft := drawn_proposal(raw_draft)!
		if kind != 'input' || !valid_drawn_key(key) || mode != 'followUp' || digest(raw_draft) != content {
			return error(turn_invalid)
		}
		for k in ['entry','content','onAbort'] { proposal[k] = field(draft,k) }
		proposal['whenBusy'] = mode
	} else if kind == 'input' {
		proposal['content'] = content
		proposal['whenBusy'] = mode
	} else if kind == 'write' {
		proposal['entry'] = {'kind':json2.Any('app.note'),'data':content}
	}
	admitted := d.state.queue.admit_submission(proposal, InboxAdmissionState{next_id:id,
		busy:d.state.run != 0,boundary:d.boundary(host,'final',d.state.next,d.state.queue.rows.len + 1)})!
	item := TurnInput{id:id,key:key,kind:kind,content:content,mode:mode,trace:trace,drawn:drawn}
	if kind == 'write' {
		// A private display note is never part of the model context.
		if admitted.status != 'done' || admitted.plan.entries.len != 1
			|| admitted.plan.first != d.allocate() { return error(turn_invalid) }
		d.state.requests << TurnInput{...item,entry:admitted.plan.first}
		d.emit('entry',admitted.plan.entries[0])
		d.emit('submission',admitted.created)
		return
	}
	if kind == 'continue' {
		if admitted.status != 'placed' { return error(turn_invalid) }
		if admitted.plan.entries.len > 0 { d.place(admitted.plan)! }
		if d.state.run == 0 { d.state.run = id }
		d.state.requests << TurnInput{...item,run:d.state.run}
		d.emit('submission',admitted.created)
		return
	}
	d.state.requests << item
	if admitted.status == 'queued' { d.emit('submission',item.row()) }
	d.place(admitted.plan)!
}

fn (mut d TurnDraft) advance(host TurnHost, final bool) ! {
	if final {
		for j, item in d.state.requests {
			if item.run != d.state.run || item.answer != 0 { continue }
			done := TurnInput{...item, answer: d.state.assistant}
			d.state.requests[j] = done
			d.emit('submission',done.row())
		}
		d.state.run = 0
	}
	d.state.assistant = 0
	d.flush_summary(host)!
	at := if final { 'final' } else { 'postTools' }
	boundary := d.boundary(host,at,d.state.next,d.state.queue.rows.len)
	plan := d.state.queue.apply_boundary(boundary)!
	d.place(plan)!
}

fn (b TurnBindings) reduce(s TurnState, op string, raw json2.Any) !TurnDraft {
	if s.seq >= 65536 { return error(turn_invalid) }
	mut d := TurnDraft{state: TurnState{...s, seq: s.seq + 1,
		requests: s.requests.clone(), messages: s.messages.clone(),
		entries: s.entries.clone(), finished: s.finished.clone()}}
	phase := s.phase()
	if op == 'model' && s.summary.owner != 0 && s.summary.active() { return error(turn_invalid) }
	if op !in ['submit','write','continue','compact','summary','abort','stopSummary','reset'] && (phase < 1 || op != ['','model','tools','plan','finish'][phase]) {
		return error(turn_invalid)
	}
	event_id := d.allocate()
	d.emit('entry',{'kind': json2.Any('vroom.turn'), 'id': event_id, 'conversationId': 1,
		'data': {'op': json2.Any(op), 'value': raw}})
	match op {
		'submit' { d.input(b.host,'input',raw)! }
		'write','continue' { d.input(b.host,op,raw)! }
		'compact' { d.begin_summary(b.host,raw)! }
		'summary' { d.summary_event(b.host,raw)! }
		'stopSummary' {
			d.abort_summary(b.host,raw)!
			if s.summary.owner != 0 { d.stop_run(b.host,'model_error')! }
		}
		'abort' { d.abort_run(b.host,raw)! }
		'reset' {
			if s.run != 0 || !turn_text(raw) { return error(turn_invalid) }
			d.append_message('pi.reset',{'role': json2.Any('user'),'content':raw,'timestamp': d.state.seq})
			d.flush_summary(b.host)!
		}
		'model' { d.model(b,raw)! }
		'tools' { d.outcomes(b,raw)! }
		'plan' { d.plan_hook(b.host,raw)! }
		'finish' { d.finish_hook(b.host,raw)! }
		else { return error(turn_invalid) }
	}
	return d
}
