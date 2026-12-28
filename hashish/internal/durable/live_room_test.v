module durable

import hashish.internal.model { ToolPrefix, encode, field, sha, str_field }
import json2
import os
import rand

fn open_live_job(root string, actor string, job string, tools bool, level string) !(string, map[string]json2.Any) {
	id := rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  0
		'action':    'create'
		'title':     'Review launch'
	})!
	mut args := {
		'action':           json2.Any('generate')
		'id':               id
		'requestId':        job
		'revision':         1
		'provider':         'local'
		'modelId':          'demo'
		'prompt':           'Check release.'
		'thinkingLevel':    level
		'runThinkingLevel': level
		'contextDigest':    sha('context')
		'policyDigest':     sha('policy')
	}
	if tools {
		args['includeTools'] = true
		args['allowToolCalls'] = true
	}
	generate(root, 'shop', actor, args)!
	return id, claim(root, 'shop', actor, id, job)!.as_map()
}

fn progress_task(root string, actor string, id string, allowed bool) !map[string]json2.Any {
	room := read_with_steps(root, 'shop', id, actor, fn [allowed] (_ map[string]json2.Any) bool {
		return allowed
	})!
	return field(room.as_map(), 'tasks').as_array()[0].as_map()
}

fn test_live_status_requires_the_current_worker_and_never_becomes_an_answer() ! {
	root := os.join_path(os.temp_dir(), 'live-status-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('one')
	other := 'mapper@' + sha('two')
	job := rand.uuid_v4()
	id, task := open_live_job(root, actor, job, false, 'medium')!
	lease := str_field(task, 'lease')
	for wrong in [rand.uuid_v4(), ''] {
		if _ := preview_thinking(root, 'shop', actor, id, job, wrong) {
			assert false
		}
	}
	if _ := preview_thinking(root, 'shop', other, id, job, lease) {
		assert false
	}
	preview_thinking(root, 'shop', actor, id, job, lease)!
	if _ := preview_thinking(root, 'shop', actor, id, job, lease) {
		assert false
	}
	first := progress_task(root, actor, id, true)!
	assert 'streamThinking' !in first && 'streamSteps' in first
	assert 'preview' !in first
	thought := field(field(first, 'streamSteps').as_map(), 'before').as_array()[0].as_map()
	assert str_field(thought, 'id') == 't:1' && field(thought, 'streaming').bool()
	assert 'streamSteps' !in progress_task(root, other, id, true)!
	assert 'streamSteps' !in progress_task(root, actor, id, false)!
	for value in [read(root, 'shop', id)!, read_with_provider(root, 'shop', id)!,
		task_info(root, 'shop', id, job)!] {
		assert !encode(value).contains('streamThinking') && !encode(value).contains('streamSteps')
	}
	preview(root, 'shop', actor, id, job, lease, 'demo', 'Ready')!
	next := progress_task(root, actor, id, true)!
	status := field(field(next, 'streamSteps').as_map(), 'before').as_array()[0].as_map()
	assert !field(status, 'streaming').bool()
	assert !encode(field(next, 'streamSteps')).contains('Ready')
	answer := {
		'text':         json2.Any('Ready to ship')
		'model':        'demo'
		'inputTokens':  10
		'outputTokens': 3
	}
	respond(root, 'shop', actor, id, job, lease, answer)!
	if _ := respond(root, 'shop', actor, id, job, lease, answer) {
		assert false
	}
	if _ := preview_thinking(root, 'shop', actor, id, job, lease) {
		assert false
	}
	assert 'streamSteps' !in progress_task(root, actor, id, true)!
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'entries').as_array().filter(str_field(it.as_map(), 'action') == 'respond').len == 1
	assert !encode(room).contains('streamThinking')
	disabled := rand.uuid_v4()
	key, off := open_live_job(root, actor, disabled, false, 'off')!
	if _ := preview_thinking(root, 'shop', actor, key, disabled, str_field(off, 'lease')) {
		assert false
	}
}

fn test_pending_arguments_stay_private_across_progress_abort_and_retry() ! {
	root := os.join_path(os.temp_dir(), 'live-calls-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('one')
	for cancel in [true, false] {
		job := rand.uuid_v4()
		id, task := open_live_job(root, actor, job, true, 'high')!
		lease := str_field(task, 'lease')
		preview_thinking(root, 'shop', actor, id, job, lease)!
		p := ToolPrefix{'provider_private_id', 'locate', 'demo', '{"query":"unreleased', 1}
		preview_tool(root, 'shop', actor, id, job, lease, str_field(task, 'toolRequestId'), p)!
		view := progress_task(root, actor, id, true)!
		assert !encode(view).contains('provider_private_id') && !encode(view).contains('unreleased')
		before := field(field(view, 'streamSteps').as_map(), 'before').as_array()
		assert before.len == 2 && str_field(before[1].as_map(), 'name') == 'locate'
		assert !field(before[0].as_map(), 'streaming').bool()
		if cancel {
			abort(root, 'shop', actor, {
				'id':        json2.Any(id)
				'action':    'abort'
				'requestId': rand.uuid_v4()
				'taskId':    job
				'revision':  5
			})!
		} else {
			fail(root, 'shop', actor, id, job, lease, true)!
			next := claim(root, 'shop', actor, id, job)!.as_map()
			assert 'streamThinking' !in next && 'toolPartial' !in next
			if _ := preview_thinking(root, 'shop', actor, id, job, lease) {
				assert false
			}
		}
		assert 'streamSteps' !in progress_task(root, actor, id, true)!
		assert !encode(read(root, 'shop', id)!).contains('unreleased')
	}
}
