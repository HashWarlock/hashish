module durable

import hashish.internal.chord
import hashish.internal.model { field, parse_json, sha, str_field }
import json2
import os
import rand

fn test_session_list_status_and_text_answers_agree_with_pinned_roam() ! {
	fixture := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-marks.json').to_string())!.as_map()
	cases := field(fixture, 'cases').as_array()
	assert cases.len == 32
	for item in cases {
		row := item.as_map()
		mut facts := {
			'activeTasks':    field(row, 'busy')
			'answerRevision': json2.Any(field(row, 'answeredAt').int())
		}
		if str_field(row, 'run') == 'failed' {
			update_attention(mut facts, {
				'action': json2.Any('fail')
				'status': json2.Any('failed')
				'reason': json2.Any('model_error')
				'detail': json2.Any('private')
			}, 1)
		}
		assert 'detail' !in facts
		assert str_field(facts, 'failureCode') == str_field(row, 'reason')
		assert status_of(facts, field(row, 'readAt').int()) == str_field(row, 'status')
	}
	answers := field(fixture, 'answers').as_array()
	assert answers.len == 10
	for item in answers {
		row := item.as_map()
		assert final_answer({
			'action':  json2.Any('respond')
			'role':    field(row, 'role')
			'message': field(row, 'text')
		}) == field(row, 'final').bool()
	}
}

fn attention_actor() string {
	return 'viewer@' + sha('attention')
}

fn attention_change(root string, id string, action string, revision int, extra map[string]json2.Any) ! {
	mut args := extra.clone()
	args['id'] = id
	args['action'] = action
	args['revision'] = revision
	args['requestId'] = rand.uuid_v4()
	apply(root, 'shop', attention_actor(), args)!
}

fn attention_turn(root string, id string, revision int, failed bool) ! {
	actor := attention_actor()
	task := rand.uuid_v4()
	generate(root, 'shop', actor, {
		'id':            json2.Any(id)
		'action':        json2.Any('generate')
		'requestId':     json2.Any(task)
		'revision':      json2.Any(revision)
		'provider':      json2.Any('local')
		'contextDigest': json2.Any(sha('context'))
		'policyDigest':  json2.Any(sha('policy'))
		'prompt':        json2.Any('Why?')
	})!
	lease := str_field(claim(root, 'shop', actor, id, task)!.as_map(), 'lease')
	preview(root, 'shop', actor, id, task, lease, 'local', 'Draft')!
	during := read(root, 'shop', id)!.as_map()
	assert status_of(during, 0) == 'working'
	assert field(during, 'answerRevision').int() <= revision
	if _ := seen_answer(root, 'shop', id, revision + 3) { assert false }
	if failed {
		fail(root, 'shop', actor, id, task, lease, false)!
		return
	}
	respond(root, 'shop', actor, id, task, lease, {
		'model': json2.Any('local')
		'text': json2.Any('Draft updated')
		'inputTokens': json2.Any(3)
		'outputTokens': json2.Any(2)
	})!
}

fn test_only_committed_active_answers_advance_a_room_including_frozen_branches() ! {
	root := os.join_path(os.temp_dir(), 'marks-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	attention_change(root, id, 'create', 0, {'title': json2.Any('Shipping')})!
	attention_turn(root, id, 1, false)!
	attention_change(root, id, 'message', 5, {'message': json2.Any('Read?')})!
	attention_turn(root, id, 6, false)!
	facts := seen_answer(root, 'shop', id, 5)!
	assert field(facts, 'answerRevision').int() == 10
	assert status_of(facts, 0) == 'idle' && status_of(facts, 5) == 'unread'
	assert status_of(seen_answer(root, 'shop', id, 10)!, 10) == 'idle'
	for invalid in [-1, 0, 1, 2, 3, 4, 6, 7, 8, 9, 11, 2147483647] {
		if _ := seen_answer(root, 'shop', id, invalid) { assert false, invalid.str() }
	}
	attention_turn(root, id, 10, true)!
	failure := seen_answer(root, 'shop', id, 10)!
	assert status_of(failure, 5) == 'failed'
	assert str_field(failure, 'failureCode') == 'declined'
	attention_change(root, id, 'reset', 14, {})!
	for answer in [5, 10] {
		if _ := seen_answer(root, 'shop', id, answer) { assert false }
	}
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'answerRevision').int() == 0 && status_of(room, 5) == 'idle'
	mut parent := id
	for cutoff in [10, 1] {
		child := rand.uuid_v4()
		attention_change(root, child, 'fork', 0, {
			'title':          json2.Any('Historical fork')
			'sourceId':       json2.Any(parent)
			'sourceRevision': json2.Any(cutoff)
		})!
		assert field(seen_answer(root, 'shop', child, 1)!, 'answerRevision').int() == 1
		if _ := seen_answer(root, 'shop', child, 10) { assert false }
		parent = child
	}
	attention_turn(root, parent, 1, false)!
	assert status_of(seen_answer(root, 'shop', parent, 1)!, 1) == 'unread'
	attention_change(root, parent, 'reset', 5, {})!
	if _ := seen_answer(root, 'shop', parent, 1) { assert false }
}

fn test_pre_index_room_recovers_without_writing_and_indexes_at_next_commit() ! {
	root := os.join_path(os.temp_dir(), 'old-room-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	attention_change(root, id, 'create', 0, {'title': json2.Any('Earlier room')})!
	attention_turn(root, id, 1, false)!
	mut old := checked_summary(chord.read(root, 'shop', id)!, 'shop')!
	old.delete('answerRevision')
	old['revision'] = 6
	chord.commit(root, 'shop', id, 5, rand.uuid_v4(), sha('legacy'), {
		'summary': json2.Any(old)
		'entry-6': json2.Any({'action': json2.Any('rename'), 'revision': json2.Any(6)})
	}, [])!
	assert field(seen_answer(root, 'shop', id, 5)!, 'answerRevision').int() == 5
	snapshot := chord.read(root, 'shop', id)!
	assert snapshot.revision == 6 && 'answerRevision' !in checked_summary(snapshot, 'shop')!
	attention_change(root, id, 'rename', 6, {'title': json2.Any('Current room')})!
	current := read(root, 'shop', id)!.as_map()
	assert field(current, 'revision').int() == 7 && field(current, 'answerRevision').int() == 5
}
