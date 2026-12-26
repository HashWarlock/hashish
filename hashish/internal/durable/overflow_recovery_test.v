module durable

import hashish.internal.chord
import hashish.internal.model { ModelFailure, digest, encode, field, sha, str_field }
import json2
import os
import rand
import time

const recovery_actor = 'mapper@' + sha('reviewer')
const recovery_prompt = 'Which parcel needs review?'
const recovery_tail = 'Keep this last message intact.'

fn recovery_signal() ModelFailure {
	return ModelFailure{ http_status: 503, provider_limit: true, context_overflow: true }
}

fn recovery_gate() GenerationHooks {
	return GenerationHooks{ overflow_review: fn (_ map[string]json2.Any) bool { return true } }
}

fn recovery_hooks() AutoSummary {
	return AutoSummary{
		allowed:        true
		pin:            sha('reviewed')
		context_window: 256
		policy:         CompactionPolicy{true, 20, 6, 10}
		retry:          {
			'enabled':         json2.Any(true)
			'maxRetries':      2
			'baseDelayMs':     1
			'maxAgentDelayMs': 8
		}
		guard:          fn () ! {}
		packet:         fn (room map[string]json2.Any, _ []json2.Any) !string { return digest(room) }
		invoke:         fn (input map[string]json2.Any) !json2.Any {
			assert !encode(input).contains(recovery_prompt)
			assert !encode(input).contains(recovery_tail)
			return {
				'model':        json2.Any('local')
				'text':         'Two parcels need review.'
				'inputTokens':  50
				'outputTokens': 6
			}
		}
	}
}

fn recovery_no_call(_ map[string]json2.Any) !json2.Any {
	assert false, 'Unexpected inference'
	return error('Unexpected inference')
}

fn recovery_case(root string, previous_retry bool) !map[string]json2.Any {
	hooks := recovery_hooks()
	id := rand.uuid_v4()
	apply(root, 'shop', recovery_actor, {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  0
		'action':    'create'
		'title':     'Delivery'
	})!
	for i, text in ['Check the outgoing parcels.', 'Review a delivery.', recovery_tail] {
		apply(root, 'shop', recovery_actor, {
			'id':        json2.Any(id)
			'requestId': rand.uuid_v4()
			'revision':  1 + i
			'action':    'message'
			'message':   text
		})!
	}
	job := rand.uuid_v4()
	original := read_context_at(root, 'shop', id, 4, 32768)!
	generate(root, 'shop', recovery_actor, {
		'id':            json2.Any(id)
		'requestId':     job
		'revision':      4
		'action':        'generate'
		'prompt':        recovery_prompt
		'provider':      'local_reply'
		'policyDigest':  hooks.pin
		'retryPolicy':   hooks.retry
		'contextDigest': digest(original)
	})!
	mut claimed := claim(root, 'shop', recovery_actor, id, job)!.as_map()
	if previous_retry {
		waiting := model_failed(root, 'shop', recovery_actor, id, job, str_field(claimed, 'lease'), ModelFailure{ http_status: 503 })!.as_map()
		deadline := field(field(waiting, 'retry').as_map(), 'at').i64()
		claimed = checkpoint(root, 'shop', recovery_actor, id, job, .claim, '', {}, false, deadline)!.as_map()
	}
	failed := model_failed(root, 'shop', recovery_actor, id, job, str_field(claimed, 'lease'), recovery_signal(), recovery_gate())!.as_map()
	assert str_field(failed, 'status') == 'failed' && 'retry' !in failed && 'overflowReview' in failed
	assert pending(root, 'shop', recovery_actor, 10)!.len == 0
	revision := if previous_retry { 9 } else { 7 }
	plan := overflow_plan(root, 'shop', recovery_actor, id, revision, job, hooks)!.as_map()
	assert field(plan, 'through').int() == 2 && field(plan, 'total').int() == 4
	assert !encode(plan).contains(recovery_prompt)
	return {
		'id':          json2.Any(id)
		'requestId':   rand.uuid_v4()
		'revision':    revision
		'provider':    'local_reply'
		'prompt':      recovery_prompt
		'autoCompact': json2.Any({
			'hash':           field(plan, 'hash')
			'share':          true
			'overflowTaskId': job
		})
	}
}

fn test_overflow_continues_same_task_and_budget_after_interruption() ! {
	root := os.join_path(os.temp_dir(), 'overflow-recovery-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := recovery_case(root, true)!
	id := str_field(args, 'id')
	job := str_field(field(args, 'autoCompact').as_map(), 'overflowTaskId')
	hooks := recovery_hooks()
	before := chord.read(root, 'shop', id)!
	// Provider accepted, then authorization ceased before shared placement.
	stopped := AutoSummary{
		...hooks
		packet: fn (room map[string]json2.Any, _ []json2.Any) !string {
			if 'contextSummary' in room { return error('Approval withdrawn') }
			return digest(room)
		}
	}
	if _ := auto_compact(root, 'shop', recovery_actor, args, stopped) {
		assert false
	}
	assert chord.read(root, 'shop', id)! == before
	restart := AutoSummary{ ...hooks, invoke: recovery_no_call }
	receipt := auto_compact(root, 'shop', recovery_actor, args, restart)!
	assert str_field(receipt.as_map(), 'taskId') == job
	assert pending(root, 'shop', recovery_actor, 10)!.len == 1
	room_task_graph(root, 'shop', id)!
	task := claim(root, 'shop', recovery_actor, id, job)!.as_map()
	assert field(task, 'attempt').int() == 2 && 'resumePending' !in task
	assert str_field(task, 'resumeRequestId') == str_field(args, 'requestId')
	input := resumed_context(root, 'shop', id, 10, task)!
	assert digest(input) == str_field(task, 'contextDigest')
	assert !encode(input).contains(recovery_prompt) && encode(input).contains(recovery_tail)
	retry := model_failed(root, 'shop', recovery_actor, id, job, str_field(task, 'lease'), ModelFailure{ http_status: 503 })!.as_map()
	assert field(retry, 'attempt').int() == 2 && 'retry' in retry
	deadline := field(field(retry, 'retry').as_map(), 'at').i64()
	last := checkpoint(root, 'shop', recovery_actor, id, job, .claim, '', {}, false, deadline)!.as_map()
	assert field(last, 'attempt').int() == 3
	exhausted := model_failed(root, 'shop', recovery_actor, id, job, str_field(last, 'lease'), ModelFailure{ http_status: 503 })!.as_map()
	assert str_field(exhausted, 'status') == 'failed' && 'retry' !in exhausted
	assert auto_compact(root, 'shop', recovery_actor, args, restart)! == receipt
	assert field(usage(root, 'shop', sha('reviewer'))!.as_map(), 'responses').int() == 1
}

fn test_only_owner_can_resume_reviewed_overflow_and_only_once() ! {
	root := os.join_path(os.temp_dir(), 'overflow-recovery-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := recovery_case(root, false)!
	id := str_field(args, 'id')
	job := str_field(field(args, 'autoCompact').as_map(), 'overflowTaskId')
	hooks := recovery_hooks()
	no_call := AutoSummary{ ...hooks, invoke: recovery_no_call }
	other := 'mapper@' + sha('other user')
	if _ := overflow_plan(root, 'shop', other, id, 7, job, no_call) {
		assert false
	}
	if _ := auto_compact(root, 'shop', other, args, no_call) {
		assert false
	}
	for key in ['provider', 'modelId', 'requestId', 'prompt', 'afterTaskId'] {
		mut wrong := args.clone()
		wrong[key] = if key == 'requestId' { job } else { 'changed' }
		if _ := auto_compact(root, 'shop', recovery_actor, wrong, no_call) {
			assert false
		}
	}
	if _ := auto_compact(root, 'shop', recovery_actor, args, AutoSummary{ ...no_call, pin: sha('withdrawn') }) {
		assert false
	}
	if _ := auto_compact(root, 'shop', recovery_actor, args, AutoSummary{ ...no_call, packet: fn (_ map[string]json2.Any, _ []json2.Any) !string {
		return sha('new catalog')
	} }) {
		assert false
	}
	ack := auto_compact(root, 'shop', recovery_actor, args, hooks)!
	assert auto_compact(root, 'shop', recovery_actor, args, no_call)! == ack
	claimed := claim(root, 'shop', recovery_actor, id, job)!.as_map()
	failed := model_failed(root, 'shop', recovery_actor, id, job, str_field(claimed, 'lease'), recovery_signal(), recovery_gate())!.as_map()
	assert 'overflowReview' !in failed && 'retry' !in failed
	assert str_field(failed, 'reason') == 'context_overflow'
	if _ := overflow_plan(root, 'shop', recovery_actor, id, 11, job, no_call) {
		assert false
	}
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'messageCount').int() == 4
	assert field(room, 'tasks').as_array().len == 1
	assert field(room, 'entries').as_array().filter(str_field(it.as_map(), 'message') == recovery_prompt).len == 1
	assert field(room, 'entries').as_array().filter(str_field(it.as_map(), 'action') == 'compact').len == 1
	assert auto_compact(root, 'shop', recovery_actor, args, no_call)! == ack
}

fn test_concurrent_edit_invalidates_approved_overflow_without_publishing() ! {
	root := os.join_path(os.temp_dir(), 'overflow-recovery-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := recovery_case(root, false)!
	id := str_field(args, 'id')
	hooks := AutoSummary{
		...recovery_hooks()
		invoke: fn [root, id] (input map[string]json2.Any) !json2.Any {
			apply(root, 'shop', recovery_actor, {
				'id':        json2.Any(id)
				'action':    'message'
				'revision':  7
				'requestId': rand.uuid_v4()
				'message':   'A newer decision.'
			})!
			return recovery_hooks().invoke(input)
		}
	}
	if _ := auto_compact(root, 'shop', recovery_actor, args, hooks) {
		assert false
	}
	latest := read(root, 'shop', id)!.as_map()
	assert field(latest, 'revision').int() == 8 && field(latest, 'activeTasks').int() == 0
	assert 'compactedThrough' !in latest
	if _ := auto_compact(root, 'shop', recovery_actor, args, AutoSummary{ ...hooks, invoke: recovery_no_call }) {
		assert false
	}
}

fn approved_turn(root string) !map[string]json2.Any {
	id := rand.uuid_v4()
	hooks := recovery_hooks()
	apply(root, 'shop', recovery_actor, {
		'id': json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision': 0
		'action': 'create'
		'title': 'Prior approval'
	})!
	for i, message in ['Check the outgoing parcels.', 'Review a delivery.', recovery_tail] {
		apply(root, 'shop', recovery_actor, {
			'id': json2.Any(id)
			'requestId': rand.uuid_v4()
			'revision': i + 1
			'action': 'message'
			'message': message
		})!
	}
	plan := summary_plan(root, 'shop', id, 4, 6)!.as_map()
	return {
		'id': json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision': 4
		'action': 'generate'
		'prompt': recovery_prompt
		'provider': 'local_reply'
		'policyDigest': hooks.pin
		'retryPolicy': hooks.retry
		'contextDigest': digest(read_context_at(root, 'shop', id, 4, 32768)!)
		'onOverflow': json2.Any({'share': json2.Any(true), 'hash': field(plan, 'hash')})
	}
}

fn test_prior_approval_recovers_once_with_a_reusable_draft_and_no_second_consent() ! {
	root := os.join_path(os.temp_dir(), 'approved-recovery-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	hooks := recovery_hooks()
	no_call := AutoSummary{ ...hooks, invoke: recovery_no_call }
	args := approved_turn(root)!
	id := str_field(args, 'id')
	job := str_field(args, 'requestId')
	pin := str_field(field(args, 'onOverflow').as_map(), 'hash')
	for invalid in [
		{'share': json2.Any(false), 'hash': pin},
		{'share': json2.Any(true), 'hash': sha('different')},
		{'share': json2.Any(true), 'hash': pin, 'other': true},
		{'hash': json2.Any(pin)},
	] {
		mut bad := json2.decode[map[string]json2.Any](encode(args))!
		bad['onOverflow'] = invalid.clone()
		if _ := generate_with_overflow(root, 'shop', recovery_actor, bad, no_call) { assert false }
	}
	for key in ['attachments','includeTools','afterTaskId','maxPolls','waitForRelease','wakeAt','autoCompact'] {
		mut bad := json2.decode[map[string]json2.Any](encode(args))!
		bad[key] = true
		if _ := generate_with_overflow(root, 'shop', recovery_actor, bad, no_call) { assert false, key }
	}
	ack := generate_with_overflow(root, 'shop', recovery_actor, args, no_call)!
	assert generate_with_overflow(root, 'shop', recovery_actor, args, no_call)! == ack
	if _ := recover_approved(root, 'shop', recovery_actor, id, job, no_call) { assert false }
	running := claim(root, 'shop', recovery_actor, id, job)!.as_map()
	model_failed(root, 'shop', recovery_actor, id, job, str_field(running, 'lease'), recovery_signal(), recovery_gate())!
	unchanged := chord.read(root, 'shop', id)!
	if _ := recover_approved(root, 'shop', 'mapper@' + sha('peer'), id, job, no_call) { assert false }
	if _ := recover_approved(root, 'shop', recovery_actor, id, job, AutoSummary{ ...no_call, pin: sha('changed') }) {
		assert false
	}
	if _ := recover_approved(root, 'shop', recovery_actor, id, job, AutoSummary{ ...no_call,
		guard: fn () ! { return error('Permission revoked') }
	}) { assert false }
	// Failure after private completion must not share a partial pair.
	interrupted := AutoSummary{ ...hooks,
		packet: fn (room map[string]json2.Any, _ []json2.Any) !string {
			if 'contextSummary' in room { return error('Publication unavailable') }
			return digest(room)
		}
	}
	if _ := recover_approved(root, 'shop', recovery_actor, id, job, interrupted) { assert false }
	assert chord.read(root, 'shop', id)! == unchanged
	saved := recover_approved(root, 'shop', recovery_actor, id, job, no_call)!.as_map()
	assert str_field(saved, 'taskId') == job && str_field(saved, 'requestId') != job
	assert pending(root, 'shop', recovery_actor, 8)!.len == 1
	resumed := claim(root, 'shop', recovery_actor, id, job)!.as_map()
	assert field(resumed, 'attempt').int() == 1 && 'onOverflow' !in resumed
	second := model_failed(root, 'shop', recovery_actor, id, job, str_field(resumed, 'lease'), recovery_signal(), recovery_gate())!.as_map()
	assert 'overflowReview' !in second && 'retry' !in second && str_field(second, 'status') == 'failed'
	if _ := recover_approved(root, 'shop', recovery_actor, id, job, no_call) { assert false }
	assert pending(root, 'shop', recovery_actor, 8)!.len == 0
	assert generate_with_overflow(root, 'shop', recovery_actor, args, no_call)! == ack
	room := read(root, 'shop', id)!.as_map()
	assert !encode(room).contains('onOverflow')
	events := field(room, 'entries').as_array()
	assert events.filter(str_field(it.as_map(), 'message') == recovery_prompt).len == 1
	assert events.filter(str_field(it.as_map(), 'action') == 'compact').len == 1
	assert field(usage(root, 'shop', sha('reviewer'))!.as_map(), 'responses').int() == 1
}

fn test_prior_approval_ends_on_new_edit_or_missing_consent() ! {
	root := os.join_path(os.temp_dir(), 'changed-recovery-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	hooks := AutoSummary{ ...recovery_hooks(), invoke: recovery_no_call }
	for authorized in [true, false] {
		mut args := approved_turn(root)!
		id := str_field(args, 'id')
		job := str_field(args, 'requestId')
		if authorized {
			generate_with_overflow(root, 'shop', recovery_actor, args, hooks)!
		} else {
			args.delete('onOverflow')
			generate(root, 'shop', recovery_actor, args)!
		}
		running := claim(root, 'shop', recovery_actor, id, job)!.as_map()
		model_failed(root, 'shop', recovery_actor, id, job, str_field(running, 'lease'), recovery_signal(), recovery_gate())!
		if authorized {
			apply(root, 'shop', recovery_actor, {
				'id': json2.Any(id)
				'requestId': rand.uuid_v4()
				'revision': 7
				'action': 'message'
				'message': 'Change the plan'
			})!
		}
		before := chord.read(root, 'shop', id)!
		if _ := recover_approved(root, 'shop', recovery_actor, id, job, hooks) { assert false }
		assert chord.read(root, 'shop', id)! == before
	}
}

fn test_scheduled_overflow_waits_for_first_lease_and_reuses_prompt_once() ! {
	root := os.join_path(os.temp_dir(), 'scheduled-overflow-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	hooks := recovery_hooks()
	no_call := AutoSummary{ ...hooks, invoke: recovery_no_call }
	mut args := approved_turn(root)!
	id := str_field(args, 'id')
	job := str_field(args, 'requestId')
	at := time.now().unix_milli() + 60000
	args['wakeAt'] = at
	mut held := args.clone()
	held['waitForRelease'] = true
	if _ := generate_with_overflow(root, 'shop', recovery_actor, held, no_call) { assert false }
	ack := generate_with_overflow(root, 'shop', recovery_actor, args, no_call)!
	if _ := checkpoint(root, 'shop', recovery_actor, id, job, .claim, '', {}, false, at - 1) { assert false }
	if _ := recover_approved(root, 'shop', recovery_actor, id, job, no_call) { assert false }
	assert !encode(read_context_at(root, 'shop', id, 5, 32768)!).contains(recovery_prompt)
	running := checkpoint(root, 'shop', recovery_actor, id, job, .claim, '', {}, false, at)!.as_map()
	assert 'wakeAt' !in running && field(running, 'attempt').int() == 1
	rejected := model_failed(root, 'shop', recovery_actor, id, job, str_field(running, 'lease'),
		recovery_signal(), recovery_gate())!.as_map()
	assert field(rejected, 'overflowReview') == json2.Any(true)
	saved := recover_approved(root, 'shop', recovery_actor, id, job, hooks)!.as_map()
	assert str_field(saved, 'taskId') == job
	assert generate_with_overflow(root, 'shop', recovery_actor, args, no_call)! == ack
	assert pending(root, 'shop', recovery_actor, 8)!.len == 1
	// Even if the clock rolls back after the recorded activation, the
	// timer stays spent and the authorized continuation keeps its attempt.
	resumed := claim(root, 'shop', recovery_actor, id, job)!.as_map()
	assert field(resumed, 'attempt').int() == 1 && 'wakeAt' !in resumed && 'onOverflow' !in resumed
	input := resumed_context(root, 'shop', id, number(field(resumed, 'inputRevision'))!, resumed)!
	assert digest(input) == str_field(resumed, 'contextDigest')
	assert !encode(input).contains(recovery_prompt) && encode(input).contains(recovery_tail)
	respond(root, 'shop', recovery_actor, id, job, str_field(resumed, 'lease'), {
		'model': json2.Any('local')
		'text': 'Delivered.'
		'inputTokens': 30
		'outputTokens': 2
	})!
	if _ := recover_approved(root, 'shop', recovery_actor, id, job, no_call) { assert false }
	assert pending(root, 'shop', recovery_actor, 8)!.len == 0
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'tasks').as_array().len == 1
	events := field(room, 'entries').as_array()
	for action in ['hold', 'generate', 'compact', 'resume', 'respond'] {
		assert events.filter(str_field(it.as_map(), 'action') == action).len == 1
	}
	assert events.filter(str_field(it.as_map(), 'message') == recovery_prompt).len == 1
	assert field(events[5].as_map(), 'activatedAt').i64() == at
}

fn recovered_file_packet(room map[string]json2.Any, attached []json2.Any) !string {
	assert attached.len == 2
	assert attached.map(str_field(it.as_map(), 'content')) == ['south-original', 'north-original']
	assert attached.all(str_field(it.as_map(), 'trust') == 'untrusted')
	return digest(json2.Any({'room': json2.Any(room), 'files': attached}))
}

fn test_file_recovery_revalidates_original_selection_without_summary_disclosure() ! {
	root := os.join_path(os.temp_dir(), 'file-overflow-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut args := approved_turn(root)!
	id := str_field(args, 'id')
	job := str_field(args, 'requestId')
	mut refs := []json2.Any{}
	for i, name in ['north', 'south'] {
		path := 'plan/' + name + '.md'
		content := name + '-original'
		apply(root, 'shop', recovery_actor, {
			'action':    json2.Any('put_file')
			'id':        id
			'requestId': rand.uuid_v4()
			'revision':  4 + i
			'path':      path
			'content':   content
		})!
		refs.prepend(json2.Any({'path': json2.Any(path), 'revision': 6, 'digest': sha(content)}))
	}
	attached := resolve_attachments(root, 'shop', id, 6, refs)!
	hooks := AutoSummary{
		...recovery_hooks()
		packet: recovered_file_packet
		invoke: fn (input map[string]json2.Any) !json2.Any {
			text := encode(input)
			assert !text.contains('-original') && !text.contains('plan/') && !text.contains('attachments')
			assert !text.contains(recovery_prompt)
			return {
				'model':        json2.Any('local')
				'text':         'Review two shipments.'
				'inputTokens':  20
				'outputTokens': 3
			}
		}
	}
	args['attachments'] = refs
	args['revision'] = 6
	args['contextDigest'] = hooks.packet(read_context_at(root, 'shop', id, 6, 32768)!.as_map(), attached)!
	plan := summary_plan(root, 'shop', id, 6, 6)!.as_map()
	args['onOverflow'] = json2.Any({'share': json2.Any(true), 'hash': field(plan, 'hash')})
	receipt := generate_with_overflow(root, 'shop', recovery_actor, args, hooks)!
	running := claim(root, 'shop', recovery_actor, id, job)!.as_map()
	failed := model_failed(root, 'shop', recovery_actor, id, job, str_field(running, 'lease'),
		recovery_signal(), recovery_gate())!.as_map()
	assert field(failed, 'overflowReview') == json2.Any(true)
	before := chord.read(root, 'shop', id)!
	// A declined source check may not leak a private draft into the room.
	denied := AutoSummary{
		...hooks
		packet: fn (room map[string]json2.Any, batch []json2.Any) !string {
			if 'contextSummary' in room { return error('File access withdrawn') }
			return recovered_file_packet(room, batch)
		}
	}
	if _ := recover_approved(root, 'shop', recovery_actor, id, job, denied) { assert false }
	assert chord.read(root, 'shop', id)! == before
	reopen := AutoSummary{ ...hooks, invoke: recovery_no_call }
	saved := recover_approved(root, 'shop', recovery_actor, id, job, reopen)!.as_map()
	assert str_field(saved, 'taskId') == job
	assert generate_with_overflow(root, 'shop', recovery_actor, args, reopen)! == receipt
	assert field(usage(root, 'shop', sha('reviewer'))!.as_map(), 'responses').int() == 1
	mut changed := args.clone()
	changed['attachments'] = refs.reverse()
	if _ := generate_with_overflow(root, 'shop', recovery_actor, changed, reopen) { assert false }
	apply(root, 'shop', recovery_actor, {
		'action':    json2.Any('remove_file')
		'id':        id
		'requestId': rand.uuid_v4()
		'revision':  field(saved, 'revision')
		'path':      'plan/north.md'
	})!
	resumed := claim(root, 'shop', recovery_actor, id, job)!.as_map()
	assert field(resumed, 'attempt').int() == 1
	revision := number(field(resumed, 'inputRevision'))!
	source := generation_source_revision(revision, resumed)!
	assert source == 6 && revision > source
	input := resumed_context(root, 'shop', id, revision, resumed)!
	assert !encode(input).contains('-original') && !encode(input).contains(recovery_prompt)
	reloaded := resolve_attachments(root, 'shop', id, source, field(resumed, 'attachments'))!
	assert reloaded == attached
	assert hooks.packet(input.as_map(), reloaded)! == str_field(resumed, 'contextDigest')
	for mode in ['drop', 'reorder', 'newer', 'queued'] {
		mut broken := json2.decode[map[string]json2.Any](encode(resumed))!
		match mode {
			'drop' { broken.delete('attachments') }
			'reorder' { broken['attachments'] = refs.reverse() }
			'newer' { broken['overflowInputRevision'] = source + 1 }
			else {
				broken['queuedRevision'] = source + 1
				if _ := generation_source_revision(revision, broken) { assert false }
				continue
			}
		}
		if _ := resumed_context(root, 'shop', id, revision, broken) { assert false, mode }
	}
	respond(root, 'shop', recovery_actor, id, job, str_field(resumed, 'lease'), {
		'model':        json2.Any('local')
		'text':         'Final review complete.'
		'inputTokens':  40
		'outputTokens': 3
	})!
	assert !encode(read(root, 'shop', id)!).contains('-original')
	assert field(usage(root, 'shop', sha('reviewer'))!.as_map(), 'responses').int() == 2
}

fn test_source_revisions_reject_conflicting_provenance() ! {
	assert generation_source_revision(10, {})! == 10
	assert generation_source_revision(10, {'queuedRevision': json2.Any(8)})! == 7
	assert generation_source_revision(10, {'queuedRevision': json2.Any(11)})! == 10
	for bad in [
		{'queuedRevision': json2.Any(0)},
		{'queuedRevision': json2.Any(12)},
		{'overflowInputRevision': json2.Any(6)},
		{'resumeRequestId': json2.Any(rand.uuid_v4())},
		{'overflowInputRevision': json2.Any(10), 'resumeRequestId': rand.uuid_v4()},
		{'overflowInputRevision': json2.Any(0), 'resumeRequestId': rand.uuid_v4()},
		{'overflowInputRevision': json2.Any(2), 'resumeRequestId': 'bad'},
	] {
		if _ := generation_source_revision(10, bad) { assert false }
	}
}

fn retained_turn(root string) !map[string]json2.Any {
	mut args := approved_turn(root)!
	args.delete('retryPolicy')
	args['includeTools'] = true
	args['allowToolCalls'] = true
	args['retainToolResults'] = true
	args['toolCallLimit'] = 2
	return args
}

fn retained_hooks() AutoSummary {
	return AutoSummary{
		...recovery_hooks()
		retry: map[string]json2.Any{}
		reads: fn (room map[string]json2.Any, task map[string]json2.Any) !ReadProjection {
			assert field(task, 'toolOutputs').as_array().len == 1
			hash := if field(room, 'revision').int() == 4 { sha('original pair') } else { sha('smaller pair') }
			return ReadProjection{digest(room), [hash]}
		}
		invoke: fn (request map[string]json2.Any) !json2.Any {
			assert !encode(request).contains('catalog-marker')
			assert !encode(request).contains('private_call')
			assert !encode(request).contains(recovery_prompt)
			return {
				'model':        json2.Any('local')
				'text':         'Review dispatch.'
				'inputTokens':  42
				'outputTokens': 3
			}
		}
	}
}

fn retained_proposal() map[string]json2.Any {
	return {
		'name':         json2.Any('find')
		'model':        'local'
		'id':           'private_call'
		'arguments':    '{"query":"route","limit":1}'
		'inputTokens':  8
		'outputTokens': 2
	}
}

fn test_retained_read_requires_complete_pair_and_survives_lease_change() ! {
	root := os.join_path(os.temp_dir(), 'read-recovery-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	hooks := retained_hooks()
	args := retained_turn(root)!
	id := str_field(args, 'id')
	job := str_field(args, 'requestId')
	generate_with_overflow(root, 'shop', recovery_actor, args, hooks)!
	running := claim(root, 'shop', recovery_actor, id, job)!.as_map()
	lease := str_field(running, 'lease')
	call := tool_intent(root, 'shop', recovery_actor, id, job, lease, retained_proposal())!.as_map()
	key := str_field(field(call, 'toolIntent').as_map(), 'requestId')
	hash := sha('original pair')
	output := '[{"id":"route","title":"catalog-marker"}]'
	for bad in ['', '2', 'x', '{"password":"do-not-persist"}', ' '.repeat(16385)] {
		if _ := retain_tool_result(root, 'shop', recovery_actor, id, job, lease, hash, key, bad) {
			assert false, bad.len.str()
		}
	}
	if _ := next_tool_result(root, 'shop', recovery_actor, id, job, lease, hash, key) { assert false }
	if _ := retain_tool_result(root, 'shop', recovery_actor, id, job, lease, hash, rand.uuid_v4(), output) {
		assert false
	}
	until := retain_tool_result(root, 'shop', recovery_actor, id, job, lease, hash, key, output)!
	if _ := retain_tool_result(root, 'shop', recovery_actor, id, job, lease, hash, key, output) { assert false }
	restored := checkpoint(root, 'shop', recovery_actor, id, job, .claim, '', {}, false, until)!.as_map()
	assert field(restored, 'toolOutputs').as_array()[0].str() == output
	if _ := model_failed(root, 'shop', recovery_actor, id, job, lease, recovery_signal(), recovery_gate()) { assert false }
	failed := model_failed(root, 'shop', recovery_actor, id, job, str_field(restored, 'lease'),
		recovery_signal(), recovery_gate())!.as_map()
	assert field(failed, 'overflowReview') == json2.Any(true)
	for value in [read(root, 'shop', id)!, task_info(root, 'shop', id, job)!] {
		assert !encode(value).contains('catalog-marker')
		assert !encode(value).contains('private_call')
		assert !encode(value).contains('toolOutputs')
	}
	wrong := AutoSummary{
		...hooks
		invoke: recovery_no_call
		reads: fn (room map[string]json2.Any, _ map[string]json2.Any) !ReadProjection {
			return ReadProjection{digest(room), [sha('changed')]}
		}
	}
	if _ := recover_approved(root, 'shop', recovery_actor, id, job, wrong) { assert false }
	recover_approved(root, 'shop', recovery_actor, id, job, hooks)!
	resumed := claim(root, 'shop', recovery_actor, id, job)!.as_map()
	assert field(resumed, 'attempt').int() == 2
	assert str_field(resumed, 'toolOutputDigest') == sha('smaller pair')
	assert field(resumed, 'toolOutputs').as_array()[0].str() == output
	intent := field(resumed, 'toolIntent').as_map()
	assert str_field(intent, 'id') == 'private_call'
	assert str_field(intent, 'requestId') != key
	at := field(resumed, 'inputRevision').int()
	resumed_context(root, 'shop', id, at, resumed)!
	for field_name in ['toolIntent', 'toolOutputs', 'toolCallLimit', 'toolRequestId', 'retainToolResults'] {
		mut changed := resumed.clone()
		changed.delete(field_name)
		if _ := resumed_context(root, 'shop', id, at, changed) { assert false, field_name }
	}
	mut replaced := resumed.clone()
	replaced['toolOutputs'] = [json2.Any('[]')]
	if _ := resumed_context(root, 'shop', id, at, replaced) { assert false }
	mut replayed := resumed.clone()
	replayed['toolIntent'] = field(call, 'toolIntent')
	if _ := resumed_context(root, 'shop', id, at, replayed) { assert false }
	next_lease := str_field(resumed, 'lease')
	mut another := retained_proposal()
	if _ := next_tool_intent(root, 'shop', recovery_actor, id, job, next_lease, another,
		sha('smaller pair')) { assert false }
	another['id'] = 'private_call_two'
	if _ := next_tool_intent(root, 'shop', recovery_actor, id, job, next_lease, another, hash) { assert false }
	next := next_tool_intent(root, 'shop', recovery_actor, id, job, next_lease, another, sha('smaller pair'))!.as_map()
	assert field(next, 'toolHistory').as_array().len == 1
	resumed_context(root, 'shop', id, at, next)!
	latest := str_field(field(next, 'toolIntent').as_map(), 'requestId')
	retain_tool_result(root, 'shop', recovery_actor, id, job, next_lease, sha('new pair'), latest, '[]')!
	another['id'] = 'private_call_extra'
	if _ := next_tool_intent(root, 'shop', recovery_actor, id, job, next_lease, another, sha('new pair')) { assert false }
	final_task := model_failed(root, 'shop', recovery_actor, id, job, next_lease,
		recovery_signal(), recovery_gate())!.as_map()
	assert 'overflowReview' !in final_task && 'toolOutputs' !in final_task
	assert str_field(final_task, 'status') == 'failed'
}

fn test_retained_read_refuses_incomplete_or_interleaved_overflow() ! {
	for cut in ['empty', 'pending', 'edited'] {
		root := os.join_path(os.temp_dir(), 'read-recovery-cut-' + rand.uuid_v4())
		defer { os.rmdir_all(root) or {} }
		args := retained_turn(root)!
		id := str_field(args, 'id')
		job := str_field(args, 'requestId')
		generate_with_overflow(root, 'shop', recovery_actor, args, retained_hooks())!
		task := claim(root, 'shop', recovery_actor, id, job)!.as_map()
		lease := str_field(task, 'lease')
		if cut != 'empty' {
			call := tool_intent(root, 'shop', recovery_actor, id, job, lease, retained_proposal())!.as_map()
			if cut == 'edited' {
				key := str_field(field(call, 'toolIntent').as_map(), 'requestId')
				retain_tool_result(root, 'shop', recovery_actor, id, job, lease, sha('original pair'), key, '[]')!
				apply(root, 'shop', recovery_actor, {
					'id': json2.Any(id)
					'requestId': rand.uuid_v4()
					'revision': 8
					'action': 'message'
					'message': 'Unrelated update.'
				})!
			}
		}
		failed := model_failed(root, 'shop', recovery_actor, id, job, lease, recovery_signal(), recovery_gate())!.as_map()
		assert 'overflowReview' !in failed && 'toolOutputs' !in failed
		if _ := recover_approved(root, 'shop', recovery_actor, id, job, retained_hooks()) { assert false }
	}
}
