module durable

import hashish.internal.chord
import hashish.internal.model { digest, field, parse_json, sha, str_field }
import json2
import os
import rand

const follow_owner = 'mapper@sha256:' + 'a'.repeat(64)
const follow_other = 'mapper@sha256:' + 'b'.repeat(64)

fn follow_request(id string, revision int, action string) map[string]json2.Any {
	return {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  revision
		'action':    action
	}
}

fn follow_room(root string) !string {
	id := rand.uuid_v4()
	mut create := follow_request(id, 0, 'create')
	create['title'] = 'Follow-ups'
	apply(root, 'shop', follow_owner, create)!
	return id
}

fn follow_turn(room string, revision int, parent string) map[string]json2.Any {
	mut turn := follow_request(room, revision, 'generate')
	turn['prompt'] = 'Follow-up at ' + revision.str()
	turn['provider'] = 'local_reply'
	turn['contextDigest'] = sha('context-' + revision.str())
	turn['policyDigest'] = sha('approved')
	if parent != '' { turn['afterTaskId'] = parent }
	return turn
}

fn follow_submit(root string, room string, revision int, parent string) !string {
	args := follow_turn(room, revision, parent)
	receipt := generate(root, 'shop', follow_owner, args)!
	assert digest(generate(root, 'shop', follow_owner, args)!) == digest(receipt)
	return str_field(receipt.as_map(), 'taskId')
}

fn follow_info(root string, room string, id string) !map[string]json2.Any {
	return task_info(root, 'shop', room, id)!.as_map()
}

fn follow_answer(root string, room string, id string) ! {
	job := claim(root, 'shop', follow_owner, room, id)!.as_map()
	respond(root, 'shop', follow_owner, room, id, str_field(job, 'lease'), {
		'model':        json2.Any('local.model')
		'text':         'Dispatch owns the request.'
		'inputTokens':  9
		'outputTokens': 4
	})!
}

fn follow_abort(root string, room string, revision int, id string) ! {
	mut args := follow_request(room, revision, 'abort')
	args['taskId'] = id
	abort(root, 'shop', follow_owner, args)!
}

fn test_follow_up_keeps_the_exact_model_including_legacy_absence() ! {
	root := os.join_path(os.temp_dir(), 'model-chain-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := follow_room(root)!
	mut first := follow_turn(id, 1, '')
	first['modelId'] = 'local.model'
	parent := str_field(generate(root, 'shop', follow_owner, first)!.as_map(), 'taskId')
	mut next := follow_turn(id, 2, parent)
	if _ := generate(root, 'shop', follow_owner, next) { assert false }
	for different in ['local.other', 'Local.model'] {
		next['modelId'] = different
		if _ := generate(root, 'shop', follow_owner, next) { assert false }
	}
	next['modelId'] = 'local.model'
	receipt := generate(root, 'shop', follow_owner, next)!
	child := str_field(receipt.as_map(), 'taskId')
	assert generate(root, 'shop', follow_owner, next)! == receipt
	assert str_field(follow_info(root, id, child)!, 'modelId') == 'local.model'
	follow_answer(root, id, parent)!
	ready := follow_info(root, id, child)!
	mut tampered := follow_info(root, id, child)!
	tampered['modelId'] = 'local.other'
	if _ := place_follow_up(root, 'shop', follow_owner, id, tampered, sha('wrong')) { assert false }
	place_follow_up(root, 'shop', follow_owner, id, ready, sha('answer'))!
	assert str_field(follow_info(root, id, child)!, 'modelId') == 'local.model'
	follow_answer(root, id, child)!
	assert generate(root, 'shop', follow_owner, next)! == receipt
	assert str_field(follow_info(root, id, child)!, 'status') == 'completed'
	// Neither direction of switching between explicit and implicit
	// selection is a continuation of the original request.
	legacy := follow_room(root)!
	job := follow_submit(root, legacy, 1, '')!
	mut extra := follow_turn(legacy, 2, job)
	extra['modelId'] = 'local.model'
	if _ := generate(root, 'shop', follow_owner, extra) { assert false }
	assert current_revision(root, 'shop', legacy)! == 2
}

fn test_follow_up_keeps_both_thinking_levels_on_the_same_model() ! {
	root := os.join_path(os.temp_dir(), 'thinking-chain-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := follow_room(root)!
	mut first := follow_turn(id, 1, '')
	first['modelId'] = 'local.model'
	first['thinkingLevel'] = 'medium'
	first['runThinkingLevel'] = 'high'
	parent := str_field(generate(root, 'shop', follow_owner, first)!.as_map(), 'taskId')
	mut next := follow_turn(id, 2, parent)
	next['modelId'] = 'local.model'
	if _ := generate(root, 'shop', follow_owner, next) { assert false }
	for changed in [['high', 'high'], ['medium', 'medium'], ['off', 'off']] {
		next['thinkingLevel'] = changed[0]
		next['runThinkingLevel'] = changed[1]
		if _ := generate(root, 'shop', follow_owner, next) { assert false }
	}
	next['thinkingLevel'] = 'medium'
	next['runThinkingLevel'] = 'high'
	receipt := generate(root, 'shop', follow_owner, next)!
	child := str_field(receipt.as_map(), 'taskId')
	follow_answer(root, id, parent)!
	ready := follow_info(root, id, child)!
	place_follow_up(root, 'shop', follow_owner, id, ready, sha('answer'))!
	follow_answer(root, id, child)!
	info := follow_info(root, id, child)!
	assert str_field(info, 'status') == 'completed'
	assert str_field(info, 'thinkingLevel') == 'medium' && str_field(info, 'runThinkingLevel') == 'high'
	assert generate(root, 'shop', follow_owner, next)! == receipt
	for event in watch(root, 'shop', id, 0, 100)! {
		assert 'thinkingLevel' !in event.as_map() && 'runThinkingLevel' !in event.as_map()
	}
	// Even explicit off is a change to a previously unspecified level.
	legacy := follow_room(root)!
	mut plain := follow_turn(legacy, 1, '')
	plain['modelId'] = 'local.model'
	job := str_field(generate(root, 'shop', follow_owner, plain)!.as_map(), 'taskId')
	mut extra := follow_turn(legacy, 2, job)
	extra['modelId'] = 'local.model'
	extra['thinkingLevel'] = 'off'
	extra['runThinkingLevel'] = 'off'
	if _ := generate(root, 'shop', follow_owner, extra) { assert false }
}

fn test_follow_up_commits_once_at_the_answer_across_retries_and_restarts() ! {
	root := os.join_path(os.temp_dir(), 'follow-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := follow_room(root)!
	first := follow_submit(root, room, 1, '')!
	draft := follow_turn(room, 2, first)
	receipt := generate(root, 'shop', follow_owner, draft)!
	second := str_field(receipt.as_map(), 'taskId')
	assert str_field(receipt.as_map(), 'afterTaskId') == first
	third := follow_submit(root, room, 3, second)!
	queued := read(root, 'shop', room)!.as_map()
	assert field(queued, 'messageCount').int() == 1
	event := field(queued, 'entries').as_array().last().as_map()
	assert str_field(event, 'action') == 'queue' && 'prompt' !in event && 'message' !in event
	graph := room_task_graph(root, 'shop', room)!.as_map()
	nodes := field(graph, 'nodes').as_array()
	assert nodes.filter(str_field(it.as_map(), 'status') == 'waiting').len == 2
	assert field(graph, 'edges').as_array().len == 2
	job := claim(root, 'shop', follow_owner, room, first)!.as_map()
	fail(root, 'shop', follow_owner, room, first, str_field(job, 'lease'), true)!
	pending_jobs := pending(root, 'shop', follow_owner, 10)!
	assert pending_jobs.len == 1 && str_field(pending_jobs[0].as_map(), 'taskId') == first
	if _ := claim(root, 'shop', follow_owner, room, second) {
		assert false
	}
	mut early := follow_info(root, room, second)!
	early['readyRevision'] = 5
	if _ := place_follow_up(root, 'shop', follow_owner, room, early, sha('early')) {
		assert false
	}
	follow_answer(root, room, first)!
	info := follow_info(root, room, second)!
	assert field(info, 'readyRevision').int() == 8
	assert field(info, 'attempt').int() == 0
	if _ := claim(root, 'shop', follow_owner, room, second) {
		assert false
	}
	mut later := follow_request(room, 8, 'message')
	later['message'] = 'Outside the answer boundary'
	apply(root, 'shop', follow_other, later)!
	if _ := place_follow_up(root, 'shop', follow_other, room, info, sha('leak')) {
		assert false
	}
	place_follow_up(root, 'shop', follow_owner, room, info, sha('answer'))!
	if _ := place_follow_up(root, 'shop', follow_owner, room, info, sha('duplicate')) {
		assert false
	}
	if _ := decline_follow_up(root, 'shop', follow_owner, room, info) {
		assert false
	}
	assert digest(generate(root, 'shop', follow_owner, draft)!) == digest(receipt)
	placed := follow_info(root, room, second)!
	assert 'waitingFor' !in placed && field(placed, 'inputRevision').int() == 8
	assert str_field(placed, 'contextDigest') == sha('answer')
	restored := read(root, 'shop', room)!.as_map()
	assert field(restored, 'tasks').as_array().len == 3
	assert field(restored, 'messageCount').int() == 4
	activated := field(restored, 'entries').as_array().last().as_map()
	assert str_field(activated, 'message') == str_field(draft, 'prompt')
	assert str_field(activated, 'role') == 'user'
	assert str_field(activated, 'afterTaskId') == first
	follow_answer(root, room, second)!
	last := follow_info(root, room, third)!
	assert field(last, 'readyRevision').int() == 12
	decline_follow_up(root, 'shop', follow_owner, room, last)!
	assert pending(root, 'shop', follow_owner, 10)!.len == 0
	assert str_field(follow_info(root, room, third)!, 'status') == 'failed'
}

fn test_follow_up_denies_forged_or_occupied_edges_and_withdraws_descendants() ! {
	root := os.join_path(os.temp_dir(), 'follow-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := follow_room(root)!
	first := follow_submit(root, room, 1, '')!
	for invalid in [rand.uuid_v4(), 'invalid', first] {
		args := follow_turn(room, 2, invalid)
		if _ := generate(root, 'shop', if invalid == first { follow_other } else { follow_owner }, args) {
			assert false
		}
	}
	for key in ['afterTaskId', 'policyDigest', 'provider', 'retryPolicy', 'readyRevision'] {
		mut proposal := follow_turn(room, 2, first)
		proposal[key] = match key {
			'afterTaskId' { field(proposal, 'requestId') }
			'provider' { json2.Any('other') }
			'retryPolicy' {
				parse_json('{"enabled":true,"maxRetries":3,"baseDelayMs":2000,"maxAgentDelayMs":60000}')!
			}
			else { json2.Any(sha('altered')) }
		}
		if _ := generate(root, 'shop', follow_owner, proposal) {
			assert false
		}
	}
	child := follow_submit(root, room, 2, first)!
	if _ := follow_submit(root, room, 3, first) {
		assert false
	}
	follow_abort(root, room, 3, child)!
	replacement := follow_submit(root, room, 4, first)!
	last := follow_submit(root, room, 5, replacement)!
	independent := follow_submit(root, room, 6, '')!
	follow_abort(root, room, 7, first)!
	for id in [replacement, last] {
		info := follow_info(root, room, id)!
		assert str_field(info, 'status') == 'aborted' && 'waitingFor' !in info
		assert str_field(info, 'reason') == 'predecessor_withdrawn'
	}
	state := read(root, 'shop', room)!.as_map()
	assert field(state, 'revision').int() == 8 && field(state, 'activeTasks').int() == 1
	assert field(state, 'messageCount').int() == 2
	assert field(room_task_graph(root, 'shop', room)!.as_map(), 'edges').as_array().len == 0
	child2 := follow_submit(root, room, 8, independent)!
	job := claim(root, 'shop', follow_owner, room, independent)!.as_map()
	fail(root, 'shop', follow_owner, room, independent, str_field(job, 'lease'), false)!
	assert str_field(follow_info(root, room, child2)!, 'reason') == 'predecessor_withdrawn'
	assert pending(root, 'shop', follow_owner, 10)!.len == 0
}

fn follow_summary(root string, id string) !map[string]json2.Any {
	snapshot := chord.select_docs(root, 'shop', id, ['summary'])!
	return checked_summary(snapshot, 'shop')!
}

fn test_independent_queue_hint_is_private_revision_bound_and_invalidated_on_follow_up() ! {
	root := os.join_path(os.temp_dir(), 'independent-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := follow_room(root)!
	first := follow_submit(root, room, 1, '')!
	second := follow_submit(root, room, 2, '')!
	assert independent_queue(follow_summary(root, room)!, 3)
	mut note := follow_request(room, 3, 'message')
	note['message'] = 'An unrelated room change'
	apply(root, 'shop', follow_owner, note)!
	summary := follow_summary(root, room)!
	assert independent_queue(summary, 4)
	assert !independent_queue(summary, 5)
	assert 'independentAt' !in list(root, 'shop')![0].as_map()
	assert 'independentAt' !in read(root, 'shop', room)!.as_map()
	follow_answer(root, room, first)!
	assert independent_queue(follow_summary(root, room)!, 6)
	child := follow_submit(root, room, 6, second)!
	assert 'independentAt' !in follow_summary(root, room)!
	// Simulate an older writer preserving an unknown field without
	// advancing it. A stale hint must never hide a waiting child.
	mut previous := follow_summary(root, room)!
	previous['independentAt'] = 6
	previous['revision'] = 8
	previous['entryCount'] = 8
	mut rename := follow_request(room, 8, 'rename')
	rename['title'] = 'Legacy writer'
	rename['actor'] = follow_owner
	rename['at'] = timestamp()
	previous['title'] = field(rename, 'title')
	chord.commit(root, 'shop', room, 7, str_field(rename, 'requestId'), digest(rename), {
		'summary': json2.Any(previous)
		'entry-8': rename
	}, [])!
	assert !independent_queue(follow_summary(root, room)!, 8)
	follow_abort(root, room, 8, second)!
	assert str_field(follow_info(root, room, child)!, 'status') == 'aborted'
	assert 'independentAt' !in follow_summary(root, room)!
	follow_submit(root, room, 9, '')!
	assert independent_queue(follow_summary(root, room)!, 10)
}
