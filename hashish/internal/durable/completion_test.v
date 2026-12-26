module durable

import hashish.internal.chord
import hashish.internal.model { encode, field, parse_json, sha, str_field }
import json2
import os
import rand

fn completion_sample(reason string, prompt int, output int, text string) map[string]json2.Any {
	return {
		'text':         json2.Any(text)
		'model':        'test.model'
		'inputTokens':  prompt
		'outputTokens': output
		'stopReason':   reason
	}
}

fn test_completion_decisions_match_pinned_durable_and_separate_ai_advisory() ! {
	fixture := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-completion.json').to_string())!.as_map()
	cases := field(fixture, 'cases').as_array()
	assert cases.len == 236
	mut flagged, empty := 0, 0
	for raw in cases {
		item := raw.as_map()
		assert field(item, 'answer').bool()
		// Chat Completions reports cached reads inside prompt_tokens.
		prompt := number(field(item, 'input'))! + number(field(item, 'cacheRead'))!
		reply := completion_sample(str_field(item, 'reason'), prompt, number(field(item, 'output'))!,
			str_field(item, 'text'))
		accepted := completion_result(reply, number(field(item, 'window'))!)!
		assert ('contextOverflow' in accepted) == field(item, 'overflow').bool(), encode(item)
		if 'contextOverflow' in accepted {
			assert field(accepted, 'contextOverflow') == json2.Any(true)
			flagged++
		}
		if str_field(accepted, 'text') == '' { empty++ }
		assert accepted.len == reply.len + int(field(item, 'overflow').bool())
		for key, value in reply { assert accepted[key]! == value }
	}
	assert flagged == 75 && empty == 81
}

fn test_completion_closed_shape_and_legacy_compatibility() ! {
	mut reply := completion_sample('stop', 101, 7, 'Ready')
	reply.delete('stopReason')
	assert completion_result(reply, 0)! == reply
	assert completion_result(reply, 101)! == reply
	flagged := completion_result(reply, 100)!
	assert field(flagged, 'contextOverflow').bool() && 'stopReason' !in flagged
	assert 'contextOverflow' !in reply
	for bad in [-1, 10000001] {
		if _ := completion_result(reply, bad) { assert false }
	}
	for pair in [['stopReason','null'], ['stopReason','"toolUse"'], ['contextWindow','100'],
		['contextOverflow','true'], ['text','""'], ['text','" "'], ['inputTokens','10000001'],
		['outputTokens','"1"'], ['text','"GH_TOKEN=synthetic"']] {
		mut altered := reply.clone()
		altered[pair[0]] = parse_json(pair[1])!
		if _ := completion_result(altered, 100) { assert false, pair.str() }
	}
	for invalid in [completion_sample('length', 99, 1, ''), completion_sample('length', 99, 0, ' '),
		completion_sample('stop', 100, 0, ''), completion_sample('length', 99, 0, 'x'.repeat(4097))] {
		if _ := completion_result(invalid, 100) { assert false }
	}
}

fn completion_turn(root string, id string, actor string, revision int, parent string) !string {
	mut args := {
		'action':        json2.Any('generate')
		'id':            id
		'revision':      revision
		'requestId':     rand.uuid_v4()
		'provider':      'demo'
		'prompt':        'Review the delivery window.'
		'contextDigest': sha('packet')
		'policyDigest':  sha('registry')
		'retryPolicy':   parse_json('{"enabled":true,"maxRetries":2,"baseDelayMs":1,"maxAgentDelayMs":12}')!
	}
	if parent != '' { args['afterTaskId'] = parent }
	return str_field(generate(root, 'shop', actor, args)!.as_map(), 'taskId')
}

fn test_length_commits_once_without_synthesizing_a_message_or_losing_a_preview() ! {
	root := os.join_path(os.temp_dir(), 'completion-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	user := sha('completion-author')
	actor := 'mapper@' + user
	apply(root, 'shop', actor, {
		'action': json2.Any('create')
		'id': id
		'revision': 0
		'requestId': rand.uuid_v4()
		'title': 'Length'
	})!
	first := completion_turn(root, id, actor, 1, '')!
	lease := str_field(claim(root, 'shop', actor, id, first)!.as_map(), 'lease')
	preview(root, 'shop', actor, id, first, lease, 'test.model', 'Cut')!
	empty := completion_sample('length', 99, 0, '')
	if _ := respond_in_window(root, 'shop', actor, id, first, lease, empty, 100) { assert false }
	partial := completion_sample('length', 120, 4, 'Cut short')
	result := respond_in_window(root, 'shop', actor, id, first, lease, partial, 100)!.as_map()
	assert str_field(result, 'status') == 'completed' && 'preview' !in result && 'retry' !in result
	assert 'contextOverflow' !in field(result, 'result').as_map()
	assert reference_text(root, 'shop', id, 'entry', 5)! == 'Cut short'
	parent := completion_turn(root, id, actor, 5, '')!
	child := completion_turn(root, id, actor, 6, parent)!
	leaf := completion_turn(root, id, actor, 7, child)!
	active := str_field(claim(root, 'shop', actor, id, parent)!.as_map(), 'lease')
	settled := respond_in_window(root, 'shop', actor, id, parent, active, empty, 100)!
	assert encode(claim(root, 'shop', actor, id, parent)!) == encode(settled)
	if _ := respond_in_window(root, 'shop', actor, id, parent, active, empty, 100) { assert false }
	assert pending(root, 'shop', actor, 8)!.len == 0
	for withdrawn in [child, leaf] {
		task := task_info(root, 'shop', id, withdrawn)!.as_map()
		assert str_field(task, 'status') == 'aborted'
		assert str_field(task, 'reason') == 'predecessor_withdrawn'
	}
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'revision').int() == 10
	assert field(room, 'activeTasks').int() == 0 && field(room, 'messageCount').int() == 3
	assert field(room, 'answerRevision').int() == 5
	last := field(room, 'entries').as_array().last().as_map()
	assert str_field(last, 'action') == 'respond' && 'message' !in last
	meta := field(last, 'result').as_map()
	assert str_field(meta, 'stopReason') == 'length' && field(meta, 'contextOverflow').bool()
	assert 'text' !in meta && 'contextWindow' !in meta
	if _ := reference_text(root, 'shop', id, 'entry', 10) { assert false }
	page := transcript_page(root, 'shop', id, {'limit': json2.Any(10), 'order': 'ascending'})!.as_map()
	assert field(page, 'total').int() == 3
	assert str_field(field(page, 'items').as_array()[1].as_map(), 'message') == 'Cut short'
	assert !encode(page).contains('stopReason')
	counts := usage(root, 'shop', user)!.as_map()
	assert field(counts, 'responses').int() == 2
	assert field(counts, 'inputTokens').int() == 219 && field(counts, 'outputTokens').int() == 4
}

fn test_reviewed_original_output_limits_match_pi_independently_of_window() ! {
	fixture := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-completion.json').to_string())!.as_map()
	rows := field(fixture, 'limits').as_array()
	assert rows.len == 99
	mut short, additional := 0, 0
	for raw in rows {
		row := raw.as_map()
		reason := str_field(row, 'reason')
		prompt := number(field(row, 'input'))! + number(field(row, 'cacheRead'))!
		output := number(field(row, 'output'))!
		limit := number(field(row, 'original'))!
		text := if reason == 'length' && output == 0 { '' } else { 'Reply' }
		reply := completion_sample(reason, prompt, output, text)
		result := completion_result(reply, number(field(row, 'window'))!, max_output_tokens: limit)!
		assert ('contextOverflow' in result) == field(row, 'overflow').bool(), encode(row)
		assert ('recoverableLength' in result) == field(row, 'short').bool(), encode(row)
		if 'recoverableLength' in result {
			assert field(result, 'recoverableLength') == json2.Any(true)
			short++
			if 'contextOverflow' !in result { additional++ }
		}
		assert 'maxOutputTokens' !in result && 'recoverableLength' !in reply
	}
	assert short == 27 && additional == 24
	mut reply := completion_sample('length', 1, 3, 'Text')
	assert completion_result(reply, 0)! == reply
	for limit in [-1, 10000001] {
		if _ := completion_result(reply, 0, max_output_tokens: limit) { assert false }
	}
	for key in ['recoverableLength', 'maxOutputTokens', 'contextOverflow'] {
		mut forged := reply.clone()
		forged[key] = true
		if _ := completion_result(forged, 0, max_output_tokens: 4) { assert false }
	}
	reply.delete('stopReason')
	if _ := completion_result(reply, 0, max_output_tokens: 4) { assert false }
}

fn completion_write(root string, id string, actor string, revision int, action string, extra map[string]json2.Any) ! {
	mut args := extra.clone()
	args['id'] = id
	args['requestId'] = rand.uuid_v4()
	args['revision'] = revision
	args['action'] = action
	apply(root, 'shop', actor, args)!
}

fn completion_entries(root string, id string, revision int) ![]json2.Any {
	room := read_context_at(root, 'shop', id, revision, 32768)!.as_map()
	assert 'emptyIndexAt' !in room && 'emptyHead' !in room && 'legacyThrough' !in room
	assert field(room, 'omittedEntries').int() == 0
	return field(room, 'entries').as_array()
}

fn test_empty_turns_survive_reopen_fork_and_reset_without_becoming_messages() ! {
	root := os.join_path(os.temp_dir(), 'empty-turns-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	actor := 'mapper@' + sha('empty-history')
	completion_write(root, id, actor, 0, 'create', {'title': json2.Any('Index')})!
	first := completion_turn(root, id, actor, 1, '')!
	second := completion_turn(root, id, actor, 2, '')!
	for task in [second, first] {
		lease := str_field(claim(root, 'shop', actor, id, task)!.as_map(), 'lease')
		result := completion_sample('length', 12, 0, '')
		saved := respond_in_window(root, 'shop', actor, id, task, lease, result, 1000, max_output_tokens: 256)!.as_map()
		assert field(field(saved, 'result').as_map(), 'recoverableLength').bool()
		assert str_field(saved, 'status') == 'completed'
		assert encode(claim(root, 'shop', actor, id, task)!) == encode(saved)
	}
	assert completion_entries(root, id, 4)!.len == 2
	assert completion_entries(root, id, 5)!.len == 3
	rows := completion_entries(root, id, 7)!
	assert rows.map(field(it.as_map(), 'revision').int()) == [2, 3, 5, 7]
	assert rows[2..].map(str_field(it.as_map(), 'taskId')) == [second, first]
	assert rows[2..].all('message' !in it.as_map())
	// Move the most recent receipt across the 32-message context page.
	for i in 0 .. 33 {
		completion_write(root, id, actor, 7 + i, 'message', {'message': json2.Any('Note ' + i.str())})!
	}
	full := completion_entries(root, id, 40)!
	assert full.len == 37 && full[..4] == rows
	branch := rand.uuid_v4()
	completion_write(root, branch, actor, 0, 'fork', {
		'sourceId': json2.Any(id)
		'title': 'Frozen receipts'
		'sourceRevision': 7
	})!
	completion_write(root, id, actor, 40, 'reset', {})!
	assert completion_entries(root, id, 41)!.len == 0
	assert completion_entries(root, id, 7)! == rows
	view := completion_entries(root, branch, 1)!
	assert view.len == 4
	assert view.all(field(it.as_map(), 'inherited').bool() && str_field(it.as_map(), 'sourceId') == id)
	assert field(view.last().as_map(), 'revision').int() == 7
	completion_write(root, branch, actor, 1, 'reset', {'message': json2.Any('Fresh start')})!
	assert completion_entries(root, branch, 2)!.len == 1
	room := read(root, 'shop', branch)!.as_map()
	assert field(room, 'messageCount').int() == 1 && field(room, 'answerRevision').int() == 0
	assert field(usage(root, 'shop', sha('empty-history'))!.as_map(), 'responses').int() == 2
}

fn test_legacy_empty_history_and_broken_links() ! {
	root := os.join_path(os.temp_dir(), 'old-receipts-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	actor := 'mapper@' + sha('legacy-history')
	completion_write(root, id, actor, 0, 'create', {'title': json2.Any('Legacy')})!
	task := completion_turn(root, id, actor, 1, '')!
	lease := str_field(claim(root, 'shop', actor, id, task)!.as_map(), 'lease')
	respond(root, 'shop', actor, id, task, lease, completion_sample('length', 1, 0, ''))!
	current := chord.select_at(root, 'shop', id, 4, ['summary', 'pins'])!
	mut old := checked_summary(current, 'shop')!
	old.delete('emptyHead')
	for stale in [true, false] {
		if stale { old['emptyIndexAt'] = 3 } else { old.delete('emptyIndexAt') }
		legacy := chord.Snapshot{id, 4, {'summary': json2.Any(old), 'pins': field(current.docs, 'pins')}}
		visible := project_context(root, 'shop', legacy, 32768)!.as_map()
		assert field(visible, 'entries').as_array() == completion_entries(root, id, 4)!
	}
	mut damaged := checked_summary(current, 'shop')!
	for wrong in [1, 2, 3, 5, -1] {
		damaged['emptyHead'] = wrong
		broken := chord.Snapshot{id, 4, {'summary': json2.Any(damaged), 'pins': field(current.docs, 'pins')}}
		if _ := project_context(root, 'shop', broken, 32768) { assert false, wrong.str() }
	}
}
