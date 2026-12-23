module durable

import hashish.internal.model { digest, encode, field, parse_json, str_field }
import json2
import os
import time

fn inbox_action_json(action InboxAction) json2.Any {
	if action.entry_id != 0 {
		return {
			'id':    json2.Any(action.submission_id)
			'entry': json2.Any(action.entry_id)
		}
	}
	return {
		'id':     json2.Any(action.submission_id)
		'status': json2.Any('unanswered')
		'reason': json2.Any(action.reason)
	}
}

fn test_inbox_against_pi() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-inbox.json').to_string()
	oracle := parse_json(raw)!.as_map()
	assert str_field(oracle, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(oracle, 'cases').as_array()
	assert cases.len == 44
	mut changes := 0
	mut placements := 0
	mut settlements := 0
	mut withdrawals := 0
	for sample in cases {
		trace := sample.as_map()
		label := str_field(trace, 'name')
		mut q := inbox_snapshot(field(trace, 'conversation').i64(), field(trace, 'items').as_array())!
		mut head := field(trace, 'head').i64()
		for row in field(trace, 'steps').as_array() {
			frame := row.as_map()
			step := field(frame, 'step').as_map()
			expected := field(frame, 'result')
			before := digest(q.items())
			mut plan := InboxPlan{}
			mut removed := []json2.Any{}
			if 'at' in step {
				plan = q.apply_boundary(InboxBoundary{
					at:             str_field(step, 'at')
					steering_mode:  str_field(step, 'steeringMode')
					follow_up_mode: str_field(step, 'followUpMode')
					now:            field(frame, 'now').i64()
					entry_ids:      field(frame, 'entryIds').as_array().map(it.i64())
					head:           head
				})!
				head = plan.head
			} else if 'remove' in step {
				plan = InboxPlan{ remaining: q.remove(field(step, 'remove').i64())! }
			} else {
				changeset := if 'abort' in step {
					q.withdraw_aborted_inputs()!
				} else {
					q.withdraw_queued_inputs(str_field(step, 'reason'))!
				}
				plan = InboxPlan{ remaining: changeset.remaining, actions: changeset.actions }
				removed = changeset.withdrawn.clone()
			}
			assert digest(q.items()) == before, label
			q = plan.remaining
			actual := {
				'actions':     json2.Any(plan.actions.map(inbox_action_json(it)))
				'entries':     json2.Any(plan.entries)
				'users':       json2.Any(plan.users.map(json2.Any(it)))
				'first':       json2.Any(plan.first)
				'reset':       json2.Any(plan.reset)
				'withdrawn':   json2.Any(removed)
				'head':        json2.Any(head)
				'items':       json2.Any(q.items())
				'queuedReset': json2.Any(q.has_reset())
				'checkpoint':  json2.Any(q.checkpoint())
			}
			assert digest(actual) == digest(expected), label + ' actual ' + encode(actual) + ' expected ' + encode(expected)
			changes++
			placements += plan.entries.len
			settlements += plan.actions.len - plan.entries.len
			withdrawals += removed.len
		}
	}
	assert [changes, placements, settlements, withdrawals] == [96, 253, 53, 15]
	probes := field(oracle, 'probes').as_array()
	assert probes.len == 32
	for raw_probe in probes {
		probe := raw_probe.as_map()
		draft := field(probe, 'draft').as_map()
		assert inbox_is_display_only(draft) == field(probe, 'display').bool()
		assert inbox_is_stale(field(probe, 'head').i64(), draft)! == field(probe, 'stale').bool()
	}
	picks := field(oracle, 'picks').as_array()
	assert picks.len == 4
	for raw_pick in picks {
		pick := raw_pick.as_map()
		assert digest(inbox_pick_input_entry(field(pick, 'input').as_map())!) == digest(field(pick, 'output'))
	}
}

fn test_inbox_rejects_invalid_envelopes() ! {
	if _ := inbox_snapshot(0, []) {
		assert false
	}
	if _ := inbox_snapshot(9007199254740992, []) {
		assert false
	}
	if _ := Inbox{}.apply_boundary(InboxBoundary{ at: 'final' }) {
		assert false
	}
	if _ := inbox_pick_input_entry({
		'kind': json2.Any('')
	}) {
		assert false
	}
	for bad in ['[0]', '[{}]', '[{"id":0,"mode":"steer","content":"text"}]',
		'[{"id":9007199254740992,"mode":"steer","content":"text"}]',
		'[{"id":1,"mode":"followUp","content":false}]',
		'[{"id":1,"mode":"steer","content":"a","onAbort":"discard"}]',
		'[{"id":1,"mode":"followUp","content":"a","conversationId":10}]',
		'[{"id":1,"mode":"steer","content":"a","entry":{"kind":"user","head":"self"}}]',
		'[{"id":1,"mode":"runner","content":"a"}]',
		'[{"id":2,"mode":"steer","content":"a"},{"id":1,"mode":"steer","content":"b"}]',
		'[{"id":1,"mode":"steer","content":"a"},{"id":1,"mode":"followUp","content":"b"}]',
		'[{"id":1,"mode":"write","entry":true}]', '[{"id":1,"mode":"write","entry":{"kind":""}}]',
		'[{"id":1,"mode":"write","entry":{"kind":"x","head":0}}]',
		'[{"id":1,"mode":"write","entry":{"kind":"x","head":"later"}}]',
		'[{"id":1,"mode":"write","entry":{"kind":"x","id":12}}]',
		'[{"id":1,"mode":"write","entry":{"kind":"x","byTaskId":12}}]',
		'[{"id":1,"mode":"write","entry":{"kind":"x","model":{}}}]',
		'[{"id":1,"mode":"write","entry":{"kind":"x","edits":null}}]',
		'[{"id":1,"mode":"write","entry":{"kind":"x"},"onAbort":"keep"}]'] {
		if _ := inbox_snapshot(1, parse_json(bad)!.as_array()) {
			assert false, bad
		}
	}
	mut nested := json2.Any(1)
	for _ in 0 .. 34 { nested = json2.Any([nested]) }
	if _ := inbox_pick_input_entry({
		'kind': json2.Any('custom')
		'data': nested
	}) {
		assert false
	}
}

fn test_inbox_failed_boundary_is_atomic_and_results_detached() ! {
	mut source := {
		'id':      json2.Any(1)
		'mode':    json2.Any('followUp')
		'content': json2.Any('question')
	}
	inputs := [json2.Any(source),
		parse_json('{"id":4,"mode":"write","entry":{"kind":"reset","head":"self"}}')!]
	q := inbox_snapshot(42, inputs)!
	before := digest(q.items())
	source['content'] = 'poison'
	assert digest(q.items()) == before
	valid := InboxBoundary{ at: 'postTools', head: 3, now: 12, entry_ids: [i64(9), 13] }
	for bad in [
		InboxBoundary{ ...valid, at: 'unknown' },
		InboxBoundary{ ...valid, steering_mode: 'one' },
		InboxBoundary{ ...valid, follow_up_mode: 'reject' },
		InboxBoundary{ ...valid, now: -1 },
		InboxBoundary{ ...valid, head: -1 },
		InboxBoundary{ ...valid, entry_ids: [i64(9)] },
		InboxBoundary{ ...valid, entry_ids: [i64(9), 9] },
		InboxBoundary{ ...valid, entry_ids: [i64(9), 8] },
		InboxBoundary{ ...valid, entry_ids: [i64(3), 8] },
		InboxBoundary{ ...valid, entry_ids: [i64(9), 9007199254740992] },
	] {
		if _ := q.apply_boundary(bad) {
			assert false
		}
		assert digest(q.items()) == before
	}
	if _ := q.remove(-1) {
		assert false
	}
	same := q.remove(7)!
	assert digest(same.items()) == before
	future := inbox_snapshot(42, [parse_json('{"id":4,"mode":"write","entry":{"kind":"note","head":12}}')!])!
	if _ := future.apply_boundary(valid) {
		assert false
	}
	plan := q.apply_boundary(valid)!
	assert plan.first == 9 && plan.head == 9 && plan.reset && plan.remaining.checkpoint()
	assert plan.users == [i64(1)]
	assert field(plan.entries[1].as_map(), 'id').i64() == 13
	assert str_field(field(plan.entries[1].as_map(), 'model').as_array()[0].as_map(), 'content') == 'question'
	withdrawal := q.withdraw_aborted_inputs()!
	assert withdrawal.withdrawn.len == 1
	assert field(withdrawal.withdrawn[0].as_map(), 'conversationId').i64() == 42
	assert withdrawal.remaining.has_reset()
	assert digest(q.items()) == before
}

fn inbox_batch(n int) !Inbox {
	mut items := []json2.Any{cap: n}
	for i in 1 .. n + 1 {
		if i % 4 == 0 {
			items << json2.Any({
				'id':    json2.Any(i)
				'mode':  json2.Any('write')
				'entry': json2.Any({
					'kind': json2.Any('summary')
					'head': json2.Any(if i % 8 == 0 { 3 } else { 4 })
				})
			})
		} else {
			items << json2.Any({
				'id':      json2.Any(i)
				'mode':    json2.Any(if i % 3 == 1 { 'steer' } else { 'followUp' })
				'content': json2.Any('example')
			})
		}
	}
	return inbox_snapshot(1, items)!
}

fn test_inbox_queue_limit() ! {
	q := inbox_batch(4096)!
	if _ := inbox_batch(4097) {
		assert false
	}
	plan := q.apply_boundary(InboxBoundary{
		at:             'final'
		head:           4
		steering_mode:  'all'
		follow_up_mode: 'all'
		entry_ids:      []i64{len: 4096, init: i64(index + 10)}
	})!
	assert plan.entries.len == 3584 && plan.users.len == 3072 && plan.actions.len == 4096
	assert plan.remaining.checkpoint()
}

fn test_inbox_benchmark() ! {
	if os.getenv('HASHISH_INBOX_BENCH') != '1' { return }
	q := inbox_batch(256)!
	b := InboxBoundary{
		at:             'final'
		head:           4
		steering_mode:  'all'
		follow_up_mode: 'all'
		entry_ids:      []i64{len: 256, init: i64(index + 10)}
	}
	mut ns := []i64{cap: 100}
	for i in 0 .. 110 {
		timer := time.new_stopwatch()
		plan := q.apply_boundary(b)!
		duration := timer.elapsed().nanoseconds()
		assert plan.entries.len == 224 && plan.users.len == 192 && plan.actions.len == 256
		assert plan.remaining.checkpoint()
		if i >= 10 { ns << duration }
	}
	mut sorted := ns.clone()
	sorted.sort()
	println(encode(json2.Any({
		'items':   json2.Any(256)
		'placed':  224
		'stale':   32
		'warmup':  10
		'samples': ns.len
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
	})))
}

fn inbox_expected_state(row map[string]json2.Any) InboxAdmissionState {
	base := InboxAdmissionState{
		next_id:      field(row, 'next').i64()
		busy:         field(row, 'busy').bool()
		failed_first: field(row, 'failedFirst').i64()
		boundary:     InboxBoundary{
			at:             'final'
			steering_mode:  str_field(row, 'steeringMode')
			follow_up_mode: str_field(row, 'followUpMode')
			now:            field(row, 'now').i64()
			entry_ids:      field(row, 'entryIds').as_array().map(it.i64())
			head:           field(row, 'head').i64()
		}
	}
	if 'existing' !in row { return base }
	existing := field(row, 'existing').as_map()
	return InboxAdmissionState{
		...base
		prior: InboxPrior{
			conversation_id: field(existing, 'conversationId').i64()
			request_id:      str_field(existing, 'requestId')
			id:              field(existing, 'id').i64()
			kind:            str_field(existing, 'type')
			status:          str_field(existing, 'status')
		}
	}
}

fn inbox_admission_view(admission InboxAdmission) json2.Any {
	mut run := map[string]json2.Any{}
	if admission.run_inputs.len > 0 {
		run['inputs'] = admission.run_inputs.map(json2.Any(it))
		run['first'] = admission.run_first
	}
	return {
		'receipt': json2.Any({
			'id':     json2.Any(admission.id)
			'status': json2.Any(admission.status)
		})
		'created': json2.Any(admission.created)
		'items':   json2.Any(admission.plan.remaining.items())
		'entries': json2.Any(admission.plan.entries)
		'actions': json2.Any(admission.plan.actions.map(inbox_action_json(it)))
		'run':     json2.Any(run)
	}
}

fn test_inbox_submission_admission_against_pi() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-inbox.json').to_string()
	admissions := field(parse_json(raw)!.as_map(), 'admissions').as_array()
	assert admissions.len == 78
	mut rejected := 0
	mut started := 0
	mut queued := 0
	mut replays := 0
	for index, item in admissions {
		row := item.as_map()
		q := inbox_snapshot(field(row, 'conversation').i64(), field(row, 'items').as_array())!
		before := digest(q.items())
		state := inbox_expected_state(row)
		draft := field(row, 'draft').as_map()
		expected := field(row, 'result').as_map()
		admission := q.admit_submission(draft, state) or {
			assert str_field(expected, 'error') == err.msg(), index.str() + ' ' + err.msg()
			assert digest(q.items()) == before
			rejected++
			continue
		}
		actual := inbox_admission_view(admission)
		assert digest(actual) == digest(expected), index.str() + ' actual ' + encode(actual) + ' expected ' + encode(expected)
		assert digest(q.items()) == before
		if admission.run_inputs.len > 0 { started++ }
		if admission.status == 'queued' { queued++ }
		if admission.created.len == 0 { replays++ }
	}
	assert [rejected, started, queued, replays] == [11, 30, 34, 4]
}

fn test_inbox_admission_scope_and_strict_policy() ! {
	q := inbox_snapshot(20, [parse_json('{"id":3,"mode":"followUp","content":"a"}')!])!
	before := digest(q.items())
	base := InboxAdmissionState{
		next_id:  6
		boundary: InboxBoundary{ at: 'final', entry_ids: [i64(33), 42] }
	}
	for bad in ['{"type":"unknown"}', '{"type":"continue","content":"a"}',
		'{"type":"write","entry":{"kind":"update","id":1}}',
		'{"type":"input","content":"a","whenBusy":"later"}',
		'{"type":"input","content":"a","whenIdle":"steer"}',
		'{"type":"input","content":"a","onAbort":true}',
		'{"type":"input","content":"a","notify":{"taskId":0,"key":"next"}}',
		'{"type":"input","content":"a","requestId":""}',
		'{"type":"input","content":"a","trace":"secret"}'] {
		if _ := q.admit_submission(parse_json(bad)!.as_map(), base) {
			assert false, bad
		}
		assert digest(q.items()) == before
	}
	draft := parse_json('{"type":"input","content":"b","requestId":"dispatch"}')!.as_map()
	prior := InboxPrior{20, 'dispatch', 3, 'input', 'queued'}
	for state in [
		InboxAdmissionState{ ...base, next_id: 3 },
		InboxAdmissionState{ ...base, prior: InboxPrior{ ...prior, conversation_id: 21 } },
		InboxAdmissionState{ ...base, prior: InboxPrior{ ...prior, request_id: 'other' } },
		InboxAdmissionState{ ...base, prior: InboxPrior{ ...prior, status: 'unknown' } },
		InboxAdmissionState{ ...base, boundary: InboxBoundary{ at: 'postTools' } },
		InboxAdmissionState{ ...base, boundary: InboxBoundary{ at: 'final' } },
	] {
		if _ := q.admit_submission(draft, state) {
			assert false
		}
		assert digest(q.items()) == before
	}
}

fn test_inbox_admission_to_context_after_queued_reset() ! {
	before := context_range([parse_json('{"id":1,"kind":"pi.user","model":[{"role":"user","content":"old input"}]}')!], true)!
	mut box := inbox_snapshot(7, [])!
	for i, raw in [
		'{"type":"input","content":"confirm dispatch","onAbort":"keep"}',
		'{"type":"write","entry":{"kind":"pi.reset","head":"self"}}',
		'{"type":"write","entry":{"kind":"pi.compaction","head":1,"model":[{"role":"user","content":"obsolete summary"}]}}',
		'{"type":"write","entry":{"kind":"display","data":"visible only"}}',
		'{"type":"input","whenBusy":"steer","content":"today","entry":{"kind":"customer","head":"self","edits":[]}}',
		'{"type":"input","content":"later"}',
	] {
		admission := box.admit_submission(parse_json(raw)!.as_map(), InboxAdmissionState{
			next_id:  i64(i + 1)
			busy:     true
			boundary: InboxBoundary{ at: 'final' }
		})!
		assert admission.status == 'queued'
		assert admission.run_inputs.len == 0 && admission.plan.entries.len == 0
		box = admission.plan.remaining
	}
	assert box.has_reset()
	// Recover the serialized queue at a later transaction.
	restored := inbox_snapshot(7, parse_json(encode(box.items()))!.as_array())!
	plan := restored.apply_boundary(InboxBoundary{
		at:        'postTools'
		entry_ids: [i64(8), 10, 12, 15]
		now:       42
	})!
	assert plan.reset && plan.head == 8
	assert plan.users == [i64(1), 5]
	assert plan.actions[1] == InboxAction{3, 0, 'stale'}
	assert plan.remaining.items().len == 1 && !plan.remaining.has_reset()
	after := before.advance(plan.entries)!
	assert before.entry(1) != none
	assert after.entry(1) == none
	view := after.view()!
	assert field(field(view, 'head').as_map(), 'id').i64() == 8
	visible := field(view, 'messages').as_array()
	assert visible.len == 2
	assert str_field(visible[0].as_map(), 'content') == 'confirm dispatch'
	assert str_field(visible[1].as_map(), 'content') == 'today'
	continuation := plan.remaining.admit_submission({
		'type': json2.Any('continue')
	}, InboxAdmissionState{
		next_id:      7
		failed_first: 8
		boundary:     InboxBoundary{ at: 'final', head: 8, now: 52, entry_ids: [i64(19)] }
	})!
	assert continuation.run_inputs == [i64(6), 7]
	assert continuation.run_first == 8
	assert continuation.plan.remaining.checkpoint()
	resumed := after.advance(continuation.plan.entries)!
	assert field(resumed.view()!, 'messages').as_array().len == 3
}
