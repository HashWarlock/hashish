module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, sha, str_field, valid_uuid }
import hashish.internal.vroom
import json2
import os
import rand

struct ToolLoopFixture {
	revision string
	traces   []ToolLoopTrace
}

struct ToolLoopTrace {
	limit      int
	recover_at int
	reason     string
	steps      []ToolLoopStep
	answer     map[string]json2.Any
	usage      map[string]json2.Any
}

struct ToolLoopStep {
	call   map[string]json2.Any
	result string
}

fn test_read_budget_and_slot_boundaries() ! {
	values := [min_int, -1, 0, 1, 2, 3, 4, 5, max_int]
	for ceiling in values {
		for n in values {
			allowed := ceiling in [1, 2, 3, 4] && n in [1, 2, 3, 4] && n <= ceiling
			assert contracts.read_budget(ceiling, n) == allowed
			assert !contracts.read_slot(ceiling, n, true)
			assert contracts.read_slot(ceiling, n, false) == (ceiling in [1, 2, 3, 4]
				&& n in [0, 1, 2, 3] && n < ceiling)
			// A one-read request omits the multi-read field entirely.
			count := model.tool_call_limit({'toolCallLimit': json2.Any(n)}, ceiling) or { 0 }
			assert count == if allowed && n > 1 { n } else { 0 }
		}
	}
	assert model.tool_call_limit({}, 4)! == 1
	for bad in [json2.Any('2'), json2.Any(false), json2.Any(2.5), json2.Any(i64(4294967298)), json2.null] {
		if _ := model.tool_call_limit({'toolCallLimit': bad}, 4) { assert false }
	}
}

fn test_pinned_sequential_tool_rounds() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-tool-loop.json').to_string()
	fixture := json2.decode[ToolLoopFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.traces.len == 28
	mut reads, restarts, capped := 0, 0, 0
	for trace in fixture.traces {
		replay_tool_loop(trace)!
		reads += trace.steps.len
		restarts += int(trace.recover_at > 0)
		capped += int(trace.reason == 'turn_limit')
	}
	assert reads == 60 && restarts == 10 && capped == 4
}

fn loop_packet(limit int) map[string]json2.Any {
	offers := ['find', 'inspect', 'prepare_context'].map(json2.Any({'name': json2.Any(it)}))
	mut packet := {
		'toolMode':   json2.Any('read')
		'modelTools': json2.Any(offers)
	}
	if limit > 1 { packet['toolCallLimit'] = limit }
	return packet
}

// Run each Pi transcript through an independent SQLite-backed room. Only
// the catalog output is synthetic. Each checkpoint binds the full packet.
fn replay_tool_loop(trace ToolLoopTrace) ! {
	root := os.join_path(os.temp_dir(), 'hashish-loop-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('catalog reader')
	actor := 'mapper@' + user
	id, job := rand.uuid_v4(), rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id':        json2.Any(id)
		'revision':  0
		'requestId': rand.uuid_v4()
		'action':    'create'
		'title':     'Catalog rounds'
	})!
	mut request := {
		'id':             json2.Any(id)
		'revision':       1
		'requestId':      job
		'action':         'generate'
		'provider':       'local'
		'modelId':        'demo'
		'prompt':         'Check the catalog.'
		'includeTools':   true
		'allowToolCalls': true
		'contextDigest':  sha('context')
		'policyDigest':   sha('policy')
	}
	if trace.limit > 1 { request['toolCallLimit'] = trace.limit }
	generate(root, 'shop', actor, request)!
	initial := claim(root, 'shop', actor, id, job)!.as_map()
	assert model.tool_call_limit(initial, 4)! == trace.limit
	mut keys := [str_field(initial, 'toolRequestId')]
	mut lease := str_field(initial, 'lease')
	mut previous := ''
	mut history := []json2.Any{}
	mut expected := ['create', 'generate', 'claim']
	mut packet := loop_packet(trace.limit)
	for i, step in trace.steps {
		if i > 0 {
			// Both a stale digest and a repeated provider call ID must
			// fail before they consume a slot or charge another response.
			if _ := next_tool_intent(root, 'shop', actor, id, job, lease, step.call, sha('stale')) {
				assert false
			}
			if _ := next_tool_intent(root, 'shop', actor, id, job, lease, trace.steps[i - 1].call, previous) {
				assert false
			}
		}
		saved := if i == 0 {
			tool_intent(root, 'shop', actor, id, job, lease, step.call)!.as_map()
		} else {
			next_tool_intent(root, 'shop', actor, id, job, lease, step.call, previous)!.as_map()
		}
		expected << 'tool_intent'
		assert 'toolOutputDigest' !in saved
		assert ('toolHistory' in saved) == (i != 0)
		if i != 0 { assert digest(field(saved, 'toolHistory')) == digest(history) }
		intent := field(saved, 'toolIntent').as_map()
		key := str_field(intent, 'requestId')
		assert valid_uuid(key) && key !in keys && key != job
		mut original := intent.clone()
		assert str_field(original, 'replay') == 'safe'
		original.delete('requestId')
		original.delete('replay')
		assert digest(original) == digest(step.call)
		next := vroom.with_tool_result(packet, intent, step.result)!
		hash := digest(next)
		if trace.recover_at == i + 1 {
			// Pi lost the host after committing intent. Expire the native
			// lease at the same point and compare the recovered prefix.
			recovered := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false,
				field(saved, 'leaseUntil').i64())!.as_map()
			expected << 'claim'
			assert str_field(recovered, 'lease') != lease
			assert str_field(recovered, 'toolRequestId') == keys[0]
			assert digest(field(recovered, 'toolIntent')) == digest(intent)
			assert digest(field(recovered, 'toolHistory')) == digest(field(saved, 'toolHistory'))
			if _ := next_tool_result(root, 'shop', actor, id, job, lease, hash, key) {
				assert false
			}
			mut rebuilt := loop_packet(trace.limit)
			for j, row in read_history(recovered, trace.limit)! {
				past := field(row.as_map(), 'intent').as_map()
				rebuilt = vroom.with_tool_result(rebuilt, past, trace.steps[j].result)!.as_map().clone()
				assert digest(rebuilt) == str_field(row.as_map(), 'digest')
			}
			assert digest(vroom.with_tool_result(rebuilt, field(recovered, 'toolIntent').as_map(),
				step.result)!) == hash
			lease = str_field(recovered, 'lease')
		}
		packet = next.as_map().clone()
		if trace.limit == 1 {
			tool_result(root, 'shop', actor, id, job, lease, hash)!
		} else {
			if _ := tool_result(root, 'shop', actor, id, job, lease, hash) { assert false }
			if _ := next_tool_result(root, 'shop', actor, id, job, lease, hash, keys.last()) {
				assert false
			}
			next_tool_result(root, 'shop', actor, id, job, lease, hash, key)!
		}
		expected << 'tool_result'
		keys << key
		previous = hash
		history << json2.Any({'intent': json2.Any(intent), 'digest': hash})
		committed := stored_task(chord.select_docs(root, 'shop', id, ['task-' + job])!, job)!
		assert str_field(committed, 'toolOutputDigest') == hash
		assert digest(field(committed, 'toolIntent')) == digest(intent)
		assert field(usage(root, 'shop', user)!.as_map(), 'responses').int() == i + 1
	}
	if trace.steps.len > 0 {
		results := if trace.limit == 1 {
			[field(packet, 'toolResult')]
		} else {
			field(packet, 'toolResults').as_array()
		}
		assert results.len == trace.steps.len
		for index, result in results {
			step := trace.steps[index]
			for key in ['name', 'id', 'arguments'] {
				assert str_field(result.as_map(), key) == str_field(step.call, key)
			}
			assert str_field(result.as_map(), 'output') == step.result
		}
	}
	if trace.steps.len == trace.limit {
		mut extra := trace.steps.last().call.clone()
		extra['id'] = 'beyond_limit'
		if _ := next_tool_intent(root, 'shop', actor, id, job, lease, extra, previous) { assert false }
	}
	view := encode(read(root, 'shop', id)!)
	assert !view.contains('toolHistory') && !view.contains('toolIntent')
	for key in keys { assert !view.contains(key) }
	for index, step in trace.steps {
		assert !view.contains(str_field(step.call, 'id'))
		assert !view.contains(str_field(history[index].as_map(), 'digest'))
	}
	mut answer := trace.answer.clone()
	if trace.reason == 'turn_limit' {
		// Pi stops unanswered. Compare spend through this common prefix.
		// A Vroom read limit still permits one final text response.
		assert trace.steps.len == trace.limit && answer.len == 0
		assert digest(usage(root, 'shop', user)!) == digest(trace.usage)
		answer = {'model': json2.Any('demo'), 'text': 'Done.', 'inputTokens': 7, 'outputTokens': 1}
	} else {
		assert trace.reason == 'answer' && answer.len == 4
	}
	completed := respond(root, 'shop', actor, id, job, lease, answer)!
	assert str_field(completed.as_map(), 'status') == 'completed'
	assert digest(claim(root, 'shop', actor, id, job)!) == digest(completed)
	expected << 'respond'
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'messageCount').int() == 2
	entries := field(room, 'entries').as_array()
	assert entries.map(str_field(it.as_map(), 'action')) == expected
	assert str_field(entries.last().as_map(), 'message') == str_field(answer, 'text')
	meter := usage(root, 'shop', user)!
	assert field(meter.as_map(), 'responses').int() == trace.steps.len + 1
	if trace.reason == 'answer' { assert digest(meter) == digest(trace.usage) }
}
