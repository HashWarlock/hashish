module durable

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
