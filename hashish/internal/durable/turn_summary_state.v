module durable

// The reducer sees a public decision or a random slot, never provider
// handles. It deterministically reconstructs both task and inbox records.
import hashish.internal.contracts
import hashish.internal.model { field, str_field, valid_uuid }
import json2

fn (mut d TurnDraft) begin_summary(host TurnHost, raw json2.Any) ! {
	cfg := host.compaction or { return error(turn_invalid) }
	if raw !is map[string]json2.Any || d.state.finished.len >= 64 { return error(turn_invalid) }
	event := raw.as_map()
	query_keys(event,['requestId','reason','focus'])!
	key := str_field(event,'requestId')
	reason := str_field(event,'reason')
	focus := str_field(event,'focus')
	if !valid_uuid(key) || reason !in ['manual','threshold'] || field(event,'focus') !is string
		|| (focus != '' && (reason != 'manual' || !text_ok(focus,256,false)))
		|| d.state.finished.any(it.request == key) { return error(turn_invalid) }
	mode, plan := d.state.compact_plan(cfg,reason == 'manual')!
	// Aborting a pending tool round removes its unanswered assistant
	// from the next prompt. Do not pin that entry as the new head.
	if mode == 0 || (d.state.phase() == 2 && plan.first_kept == d.state.assistant) {
		return error(turn_invalid)
	}
	if mode != 1 { d.state.checked_run = d.state.run }
	id := d.allocate()
	d.state.summary = TurnSummary{
		id: id
		request: key
		reason: reason
		focus: focus
		origin: d.state.run
		owner: if mode == 3 { d.state.run } else { 0 }
		phase: 'select'
		plan: plan
		source: d.state.entries.clone()
	}
	d.write_summary()
}

fn (mut d TurnDraft) write_summary() {
	q := d.state.summary
	mut input := {'reason': json2.Any(q.reason),'requestId':q.request}
	if q.focus != '' { input['instructions'] = q.focus }
	if q.owner != 0 { input['blockingRun'] = q.owner }
	mut state := json2.Any(json2.null)
	if q.route() > 0 {
		mut saved := {
			'phase': json2.Any(q.phase)
			'tail': q.plan.tail
			'firstKept': q.plan.first_kept
			'maxTokens': q.plan.max_tokens
			'polls': q.polls
		}
		if q.ticket != '' { saved['providerTicket'] = q.ticket }
		if q.phase == 'poll' {
			state = json2.Any({'status': json2.Any('sleeping'),'checkpoint':saved,'until':q.due})
		} else {
			state = json2.Any({'status': json2.Any('pending'),'checkpoint':saved})
		}
	} else if q.phase in ['aborted','failed'] {
		state = json2.Any({'status': json2.Any('terminal'),'outcome':{'status':json2.Any(q.phase)}})
	} else {
		mut result := map[string]json2.Any{}
		if q.submission > 0 { result['submissionId'] = q.submission }
		else if q.entry > 0 { result['entryId'] = q.entry }
		state = task_terminal(result)
	}
	d.emit('task',{'id':json2.Any(q.id),'conversationId':1,'kind':'pi.compaction','version':1,
		'background':q.background(),'input':input,'abortRequested':false,'state':state})
}

fn (mut d TurnDraft) summary_done(phase string, entry i64) {
	q := TurnSummary{...d.state.summary,phase:phase,entry:entry,source:[],pending:Inbox{},ticket:'',due:0}
	d.state.summary = q
	d.state.finished << q
}

fn (mut d TurnDraft) summary_event(host TurnHost, raw json2.Any) ! {
	cfg := host.compaction or { return error(turn_invalid) }
	if raw !is map[string]json2.Any || raw.as_map().len != 3 { return error(turn_invalid) }
	q := d.state.summary
	if str_field(raw.as_map(),'requestId') != q.request { return error(turn_invalid) }
	now := query_id(raw.as_map(),'at')!
	phase := contracts.turn_summary_dispatch(q.route(),now,q.due,q.polls,cfg.max_polls,true)
	event := query_object(raw.as_map(),'result')!
	kind := str_field(event,'kind')
	if phase == 1 {
		match kind {
			'provider' {
				if event.len != 1 { return error(turn_invalid) }
				d.state.summary = TurnSummary{...q,phase:'summarize'}
			}
			'decline','summary' {
				name := str_field(event,'hook')
				if !cfg.before.any(it.name == name) { return error(turn_invalid) }
				if kind == 'decline' {
					if event.len != 2 { return error(turn_invalid) }
					d.summary_done('declined',0)
				} else {
					if event.len != 3 || !turn_text(field(event,'summary')) { return error(turn_invalid) }
					d.admit_marker(host,str_field(event,'summary'))!
				}
			}
			else { return error(turn_invalid) }
		}
	} else if phase in [2,3] {
		polls := q.polls + int(phase == 3)
		d.state.summary = TurnSummary{...q,polls:polls}
		if kind == 'wait' {
			delay := query_id(event,'delayMs')!
			slot := str_field(event,'ticket')
			if event.len != 3 || delay < 0 || delay > 600000 || field(event,'ticket') !is string
				|| (cfg.deferred_api == '') != (slot == '') || (slot != '' && (!valid_uuid(slot) || slot == q.ticket))
				|| !contracts.poll_available(polls,cfg.max_polls) { return error(turn_invalid) }
			due := contracts.poll_deadline(now,q.due,int(delay))
			if due == 0 { return error(turn_invalid) }
			d.state.summary = TurnSummary{...q,phase:'poll',due:due,polls:polls,ticket:slot,source:[]}
		} else if kind == 'failed' && event.len == 1 {
			d.summary_done('failed',0)
			if q.owner != 0 { d.stop_run(host,'model_error')! }
		} else if kind == 'answer' && event.len == 4 {
			input := query_id(event,'inputTokens')!
			output := query_id(event,'outputTokens')!
			if input < 0 || output < 0 || input > 10000000 || output > 10000000
				|| !turn_text(field(event,'text')) { return error(turn_invalid) }
			d.admit_marker(host,str_field(event,'text'))!
			if contracts.turn_summary_charge(phase,true,true) {
				d.state.usage = add_usage(d.state.usage,Usage{input:input,output:output,total_tokens:input+output})!
				d.state.charged++
			}
		} else { return error(turn_invalid) }
	} else { return error(turn_invalid) }
	d.write_summary()
}

fn (mut d TurnDraft) abort_summary(host TurnHost, raw json2.Any) ! {
	q := d.state.summary
	if host.compaction == none || raw !is string || raw.str() != q.request
		|| !contracts.turn_summary_cancel(q.owner,d.state.run,true,q.route()>0) {
		return error(turn_invalid)
	}
	d.summary_done('aborted',0)
	d.write_summary()
}

// Keep an independent, already running summary or a pending marker.
// The next valid boundary will place that marker ahead of user input.
fn (mut d TurnDraft) abort_run(host TurnHost, raw json2.Any) ! {
	run := d.state.run
	if run == 0 || !jsonl_integer({'run':raw},'run',1) || raw.i64() != run { return error(turn_invalid) }
	q := d.state.summary
	if contracts.turn_summary_cancel(q.owner,run,false,q.route()>0) {
		d.abort_summary(host,q.request)!
	}
	d.stop_run(host,'aborted')!
}

// A stopped blocking task must never release a generation with the
// over-budget prompt. Settle its inputs in the same commit.
fn (mut d TurnDraft) stop_run(host TurnHost, reason string) ! {
	run := d.state.run
	if run == 0 { return error(turn_invalid) }
	if d.state.phase() == 2 {
		// Never send an orphaned tool request to the next model.
		d.state.entries = d.state.entries[..d.state.entries.len-1].clone()
		d.state.messages = d.state.messages[..d.state.messages.len-1].clone()
	}
	if d.state.hook_id != 0 {
		d.hook_record(host,{'status':json2.Any('terminal'),'outcome':{'status':json2.Any('aborted')}})
	}
	mut remaining := inbox_snapshot(1,[])!
	if reason == 'aborted' {
		remaining = d.state.queue.withdraw_aborted_inputs()!.remaining
	}
	for j,item in d.state.requests {
		if item.answer != 0 || item.reason != '' || (item.run != run && item.entry > 0) { continue }
		if item.drawn && remaining.rows.any(it.id == item.id) { continue }
		stopped := TurnInput{...item,reason:reason}
		d.state.requests[j] = stopped
		d.emit('submission',stopped.row())
	}
	d.state.queue = remaining
	d.state.run = 0
	d.state.assistant = 0
	d.state.calls = []
	d.state.results = []
	d.state.hook_id = 0
	d.state.hook = json2.null
}
