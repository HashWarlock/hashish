module durable

import hashish.internal.model { field, parse_json, sha, str_field }
import json2
import os
import rand
import time

// Pi entry IDs share an allocator with other records. The reference maps
// those IDs to the Vroom revision that committed the corresponding action.
fn check_idle_reset_view(root string, id string, step map[string]json2.Any, historical bool) ! {
	revision := field(step, 'revision').int()
	expected := field(step, 'result').as_map()
	messages := field(expected, 'messages').as_array()
	mut query := {
		'limit': json2.Any(100)
		'order': json2.Any('ascending')
	}
	if historical { query['atRevision'] = revision }
	view := if historical {
		read_context_at(root, 'shop', id, revision, 32768)!.as_map()
	} else {
		read_context(root, 'shop', id, 32768)!.as_map()
	}
	assert field(view, 'revision').int() == revision
	assert field(view, 'resetRevision').int() == field(expected, 'resetRevision').int()
	assert field(view, 'messageCount').int() == messages.len
	assert field(view, 'omittedEntries').int() == 0
	entries := field(view, 'entries').as_array()
	assert entries.len == messages.len
	page := transcript_page(root, 'shop', id, query)!.as_map()
	assert field(page, 'revision').int() == revision
	assert field(page, 'total').int() == messages.len
	assert !field(page, 'more').bool()
	items := field(page, 'items').as_array()
	assert items.len == messages.len
	for i, value in messages {
		want := value.as_map()
		entry := entries[i].as_map()
		item := items[i].as_map()
		assert str_field(entry, 'action') == str_field(want, 'action')
		assert field(entry, 'revision').int() == field(want, 'revision').int()
		assert str_field(entry, 'message') == str_field(want, 'message')
		assert field(item, 'id').int() == i + 1
		assert field(item, 'revision').int() == field(want, 'revision').int()
		assert str_field(item, 'sourceId') == id
		assert str_field(item, 'role') == str_field(want, 'role')
		assert str_field(item, 'message') == str_field(want, 'message')
	}
}

fn test_idle_resets_match_pi_live_and_historical_contexts() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-idle-reset.json').to_string()
	fixture := parse_json(raw)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	scenarios := field(fixture, 'scenarios').as_array()
	assert scenarios.len == 3
	root := os.join_path(os.temp_dir(), 'idle-reset-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'reviewer@' + sha('reviewer')
	mut views := 0
	mut clear := 0
	mut handoff := 0
	for example in scenarios {
		id := rand.uuid_v4()
		apply(root, 'shop', actor, {
			'id': json2.Any(id)
			'action': 'create'
			'title': 'Reset comparison'
			'requestId': rand.uuid_v4()
			'revision': 0
		})!
		steps := field(example.as_map(), 'steps').as_array()
		for i, raw_step in steps {
			step := raw_step.as_map()
			mut args := field(step, 'input').as_map().clone()
			if str_field(args, 'action') == 'reset' {
				if 'message' in args { handoff++ } else { clear++ }
			}
			args['id'] = id
			args['revision'] = i + 1
			args['requestId'] = rand.uuid_v4()
			receipt := apply(root, 'shop', actor, args)!.as_map()
			assert field(receipt, 'revision').int() == field(step, 'revision').int()
			check_idle_reset_view(root, id, step, false)!
			views++
		}
		for step in steps {
			check_idle_reset_view(root, id, step.as_map(), true)!
		}
	}
	assert views == 14 && clear == 5 && handoff == 4
}

// Include SQLite commit and reconstruction of the new context. Validate
// the note, its ordinal boundary and the retry receipt outside the timer.
fn test_idle_reset_commit_and_read_benchmark() ! {
	if os.getenv('HASHISH_RESET_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'reset-bench-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'reviewer@' + sha('reviewer')
	id := rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id': json2.Any(id)
		'action': 'create'
		'title': 'Review'
		'requestId': rand.uuid_v4()
		'revision': 0
	})!
	mut ns := []i64{cap: 100}
	for i in 0 .. 110 {
		note := 'Decision ' + i.str() + ' · Confirm the delivery window with Operations.'
		args := {
			'id': json2.Any(id)
			'action': 'reset'
			'message': note
			'requestId': rand.uuid_v4()
			'revision': i + 1
		}
		timer := time.new_stopwatch()
		receipt := apply(root, 'shop', actor, args)!
		view := read_context(root, 'shop', id, 32768)!.as_map()
		elapsed := timer.elapsed().nanoseconds()
		entries := field(view, 'entries').as_array()
		if field(receipt.as_map(), 'revision').int() != i + 2
			|| field(view, 'resetRevision').int() != i + 2
			|| field(view, 'messageCount').int() != 1 || entries.len != 1
			|| str_field(entries[0].as_map(), 'message') != note
			|| apply(root, 'shop', actor, args)! != receipt {
			return error('Inconsistent continuation')
		}
		if i >= 10 { ns << elapsed }
	}
	mut ranked := ns.clone()
	ranked.sort()
	println(json2.encode({
		'warmup': json2.Any(10)
		'samples': 100
		'lastRevision': 111
		'afterAnswer': time_queued_reset(root, false)!
		'afterTools': time_queued_reset(root, true)!
		'ns': json2.Any(ns.map(json2.Any(it)))
		'p50Ns': ranked[49]
		'p95Ns': ranked[94]
		'p99Ns': ranked[98]
	}))
}

const reset_actor = 'mapper@sha256:' + 'a'.repeat(64)

fn reset_edit(id string, revision int, action string) map[string]json2.Any {
	return {
		'id': json2.Any(id)
		'action': action
		'revision': revision
		'requestId': rand.uuid_v4()
	}
}

fn reset_turn(root string, id string, revision int, parent string, tools bool) !string {
	mut args := reset_edit(id, revision, 'generate')
	args['prompt'] = if parent == '' { 'Old input' } else { 'Fresh question' }
	args['provider'] = 'local'
	args['contextDigest'] = sha('context')
	args['policyDigest'] = sha('approved')
	if parent != '' { args['afterTaskId'] = parent }
	if tools {
		args['allowToolCalls'] = true
		args['includeTools'] = true
	}
	return str_field(generate(root, 'shop', reset_actor, args)!.as_map(), 'taskId')
}

fn reset_running(root string, tools bool) !(string, string, string) {
	id := rand.uuid_v4()
	mut create := reset_edit(id, 0, 'create')
	create['title'] = 'Fresh range'
	apply(root, 'shop', reset_actor, create)!
	job := reset_turn(root, id, 1, '', tools)!
	lease := str_field(claim(root, 'shop', reset_actor, id, job)!.as_map(), 'lease')
	if tools {
		tool_intent(root, 'shop', reset_actor, id, job, lease, {
			'id': json2.Any('delivery')
			'name': 'find'
			'arguments': '{"query":"private"}'
			'model': 'demo'
			'inputTokens': 14
			'outputTokens': 2
		})!
	} else {
		preview(root, 'shop', reset_actor, id, job, lease, 'demo', 'First')!
	}
	return id, job, lease
}

fn reset_reply() map[string]json2.Any {
	return {
		'model': json2.Any('demo')
		'text': 'First answer'
		'inputTokens': 9
		'outputTokens': 2
	}
}

fn reset_view(root string, id string, revision int) ![]string {
	view := read_context_at(root, 'shop', id, revision, 32768)!.as_map()
	return field(view, 'entries').as_array().map(str_field(it.as_map(), 'message'))
}

fn test_busy_reset_matches_pinned_inbox_and_generation_boundaries() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-queued-resets.json').to_string()
	data := parse_json(raw)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	traces := field(data, 'cases').as_array()
	assert traces.len == 12
	root := os.join_path(os.temp_dir(), 'busy-reset-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	for trace in traces {
		row := trace.as_map()
		tools := str_field(row, 'at') == 'postTools'
		id, job, lease := reset_running(root, tools)!
		follow := str_field(row, 'follow')
		handoff := str_field(row, 'handoff')
		mut child := ''
		if follow == 'before' { child = reset_turn(root, id, 4, job, false)! }
		mut args := reset_edit(id, 4 + int(child != ''), 'reset')
		args['taskId'] = job
		if handoff != '' { args['message'] = handoff }
		admitted := apply(root, 'shop', reset_actor, args)!
		assert str_field(admitted.as_map(), 'action') == 'queue_reset'
		if follow == 'after' { child = reset_turn(root, id, 5, job, false)! }
		before := 5 + int(child != '')
		room := read(root, 'shop', id)!.as_map()
		assert str_field(room, 'resetTaskId') == job
		assert !json2.encode(room).contains('Handoff') && !json2.encode(room).contains('resetRequest')
		assert reset_view(root, id, before)! == ['Old input']
		assert apply(root, 'shop', reset_actor, args)! == admitted
		if tools {
			assert tool_result(root, 'shop', reset_actor, id, job, lease, sha('output'))! == 0
		} else {
			respond(root, 'shop', reset_actor, id, job, lease, reset_reply())!
		}
		if _ := respond(root, 'shop', reset_actor, id, job, lease, reset_reply()) { assert false }
		settled := read(root, 'shop', id)!.as_map()
		head := before + 2
		assert field(settled, 'revision').int() == head && field(settled, 'resetRevision').int() == head
		assert 'resetTaskId' !in settled
		log := field(settled, 'entries').as_array()
		assert str_field(log[before].as_map(), 'action') == if tools { 'tool_result' } else { 'respond' }
		assert str_field(log[before + 1].as_map(), 'action') == 'reset'
		assert field(log[before + 1].as_map(), 'queueRequestId') == field(args, 'requestId')
		old := if tools { ['Old input'] } else { ['Old input', 'First answer'] }
		assert reset_view(root, id, head - 1)! == old
		fresh := if handoff == '' { []string{} } else { [handoff] }
		assert reset_view(root, id, head)! == fresh
		parent := task_info(root, 'shop', id, job)!.as_map()
		done := str_field(parent, 'status') == 'completed'
		assert str_field(row, 'outcome') == if done { 'done' } else { 'unanswered' }
		assert str_field(row, 'reason') == if done { 'answer' } else { str_field(parent, 'reason') }
		assert str_field(parent, 'status') == if tools { 'aborted' } else { 'completed' }
		if child != '' {
			ready := task_info(root, 'shop', id, child)!.as_map()
			assert field(ready, 'readyRevision').int() == head
			assert str_field(ready, 'readyReset') == if handoff == '' { 'empty' } else { 'handoff' }
			place_follow_up(root, 'shop', reset_actor, id, ready, sha('fresh'))!
			if _ := place_follow_up(root, 'shop', reset_actor, id, ready, sha('fresh')) { assert false }
			assert field(task_info(root, 'shop', id, child)!.as_map(), 'inputRevision').int() == head
		}
		assert reset_view(root, id, head + int(child != ''))! == field(row, 'active').as_array().map(it.str())
		assert apply(root, 'shop', reset_actor, args)! == admitted
	}
}

fn test_pending_reset_excludes_unrelated_tasks_replays_and_cancelled_work() ! {
	root := os.join_path(os.temp_dir(), 'fence-reset-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	for way in ['abort', 'fail', 'unrelated', 'retry'] {
		id, job, lease := reset_running(root, false)!
		mut args := reset_edit(id, 4, 'reset')
		args['taskId'] = job
		args['message'] = 'After'
		if _ := apply(root, 'shop', 'mapper@' + sha('peer'), args) { assert false }
		if way == 'unrelated' {
			reset_turn(root, id, 4, '', false)!
			args['revision'] = 5
			if _ := apply(root, 'shop', reset_actor, args) { assert false }
			continue
		}
		apply(root, 'shop', reset_actor, args)!
		args['message'] = 'Changed'
		if _ := apply(root, 'shop', reset_actor, args) { assert false }
		args['revision'] = 5
		args['requestId'] = rand.uuid_v4()
		if _ := apply(root, 'shop', reset_actor, args) { assert false }
		if _ := reset_turn(root, id, 5, '', false) { assert false }
		if _ := respond(root, 'shop', reset_actor, id, job, rand.uuid_v4(), reset_reply()) { assert false }
		if way == 'abort' {
			args.delete('message')
			args['action'] = 'abort'
			abort(root, 'shop', reset_actor, args)!
		} else {
			fail(root, 'shop', reset_actor, id, job, lease, way == 'retry')!
		}
		current := read(root, 'shop', id)!.as_map()
		assert field(current, 'resetRevision').int() == 0
		assert ('resetTaskId' in current) == (way == 'retry')
		if way == 'retry' {
			next := claim(root, 'shop', reset_actor, id, job)!.as_map()
			respond(root, 'shop', reset_actor, id, job, str_field(next, 'lease'), reset_reply())!
			assert reset_view(root, id, 9)! == ['After']
		}
	}
}

fn time_queued_reset(root string, tools bool) !json2.Any {
	mut ns := []i64{cap: 100}
	output := sha('output')
	for i in 0 .. 110 {
		id, job, lease := reset_running(root, tools)!
		child := reset_turn(root, id, 4, job, false)!
		mut args := reset_edit(id, 5, 'reset')
		args['taskId'] = job
		args['message'] = 'Continue here'
		apply(root, 'shop', reset_actor, args)!
		timer := time.new_stopwatch()
		if tools {
			tool_result(root, 'shop', reset_actor, id, job, lease, output)!
		} else {
			respond(root, 'shop', reset_actor, id, job, lease, reset_reply())!
		}
		view := read_context(root, 'shop', id, 32768)!.as_map()
		elapsed := timer.elapsed().nanoseconds()
		cut := field(view, 'resetRevision').int()
		ready := task_info(root, 'shop', id, child)!.as_map()
		if cut != 8 || field(ready, 'readyRevision').int() != cut
			|| field(view, 'entries').as_array().map(str_field(it.as_map(), 'message')) != ['Continue here'] {
			return error('Inconsistent queued reset')
		}
		if i >= 10 { ns << elapsed }
	}
	mut sorted := ns.clone()
	sorted.sort()
	return {
		'warmup': json2.Any(10)
		'samples': 100
		'ns': json2.Any(ns.map(json2.Any(it)))
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
	}
}

fn test_expired_writer_cannot_partially_apply_a_reset_or_wake_the_child() ! {
	root := os.join_path(os.temp_dir(), 'reset-lease-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	for tools in [false, true] {
		id, job, lease := reset_running(root, tools)!
		child := reset_turn(root, id, 4, job, false)!
		mut args := reset_edit(id, 5, 'reset')
		args['taskId'] = job
		args['message'] = 'Survives reclaim'
		admitted := apply(root, 'shop', reset_actor, args)!
		before := read(root, 'shop', id)!
		deadline := field(task_info(root, 'shop', id, job)!.as_map(), 'leaseUntil').i64()
		mut ticks := [deadline, deadline - 1]
		late := fn [mut ticks] () i64 { return ticks.pop() }
		op := if tools { Operation.tool_result } else { Operation.respond }
		reply := if tools { { 'digest': json2.Any(sha('result')) } } else { reset_reply() }
		if _ := checkpoint_at(root, 'shop', reset_actor, id, job, op, lease, reply, false, late) {
			assert false
		} else {
			assert err.msg() == 'Vroom task lease lost'
		}
		assert read(root, 'shop', id)! == before
		assert 'readyRevision' !in task_info(root, 'shop', id, child)!.as_map()
		next := checkpoint(root, 'shop', reset_actor, id, job, .claim, '', {}, false, deadline)!.as_map()
		new_lease := str_field(next, 'lease')
		assert new_lease != lease
		if _ := checkpoint(root, 'shop', reset_actor, id, job, op, lease, reply, false, deadline + 1) {
			assert false
		}
		checkpoint(root, 'shop', reset_actor, id, job, op, new_lease, reply, false, deadline + 1)!
		assert reset_view(root, id, 9)! == ['Survives reclaim']
		assert field(task_info(root, 'shop', id, child)!.as_map(), 'readyRevision').int() == 9
		assert apply(root, 'shop', reset_actor, args)! == admitted
	}
}
