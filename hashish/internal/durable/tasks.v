module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field, valid_digest }
import json2
import rand
import time

// Only trusted callers that have resolved an approved read-only skill submit
// work. An ordinary transcript edit cannot create or settle a task.
pub fn submit(root string, product string, actor string, args map[string]json2.Any) !json2.Any {
	return write(root, product, actor, args, 'submit')!
}

pub fn abort(root string, product string, actor string, args map[string]json2.Any, hooks GenerationHooks) !json2.Any {
	return write_attempt(root, product, actor, args, 'abort', 7, fn () ! {}, hooks)!
}

fn stored_task(snapshot chord.Snapshot, id string) !map[string]json2.Any {
	record := snapshot.docs['task-' + id] or { return error('Unknown Vroom task') }
	task := record.as_map()
	if str_field(task, 'id') != id { return error('Inconsistent Vroom task') }
	check_tool_state(task)!
	if 'toolPartial' in task { checked_prefix(task, field(task, 'toolPartial').as_map())! }
	if !valid_thinking_choice(task) { return error('Invalid stored Vroom thinking levels') }
	if 'attachments' in task || 'includeTools' in task {
		// A placed follow-up advances its input to the answer boundary.
		// Its files stay at the revision immediately before admission.
		input := number(field(task, 'inputRevision'))!
		if str_field(task, 'kind') != 'generation' || input >= snapshot.revision
			|| ('queuedRevision' in task) != ('afterTaskId' in task) {
			return error('Invalid stored Vroom attachment owner')
		}
		original := generation_source_revision(input, task)!
		if 'queuedRevision' in task { validate_id(str_field(task, 'afterTaskId'))! }
		if ('waitingFor' in task && original != input)
			|| ('includeTools' in task && field(task, 'includeTools') != json2.Any(true)) {
			return error('Invalid Vroom model context selection')
		}
		if 'attachments' in task { validate_attachments(field(task, 'attachments'), original)! }
	}
	if 'modelId' in task {
		model_id := str_field(task, 'modelId')
		if str_field(task, 'kind') != 'generation' || !valid_name(str_field(task, 'provider'))
			|| !valid_model(model_id) {
			return error('Invalid stored Vroom model ID')
		}
		for key in ['preview', 'result'] {
			if key in task && str_field(field(task, key).as_map(), 'model') != model_id {
				return error('Inconsistent stored Vroom model')
			}
		}
	}
	return task.clone()
}

fn edit_task(root string, product string, snapshot chord.Snapshot, mut summary map[string]json2.Any, mut entry map[string]json2.Any,
	mut put map[string]json2.Any) ! {
	action := str_field(entry, 'action')
	if action in ['submit', 'generate'] {
		id := str_field(entry, 'requestId')
		entry['taskId'] = id
		mut task := {
			'id':         json2.Any(id)
			'actor':      field(entry, 'actor')
			'createdAt':  field(entry, 'at')
			'updatedAt':  field(entry, 'at')
			'status':     json2.Any('pending')
			'attempt':    json2.Any(0)
			'leaseUntil': json2.Any(i64(0))
		}
		if action == 'generate' {
			task['kind'] = 'generation'
			if 'attachments' in entry {
				refs := field(entry, 'attachments')
				project_attachments(snapshot, refs)!
				task['attachments'] = refs
				entry.delete('attachments')
			}
			if 'retryPolicy' in entry {
				task['retryPolicy'] = field(entry, 'retryPolicy')
				entry.delete('retryPolicy')
			}
			if 'maxPolls' in entry {
				task['maxPolls'] = field(entry, 'maxPolls')
				entry.delete('maxPolls')
			}
			if 'onOverflow' in entry {
				task['onOverflow'] = field(entry, 'onOverflow')
				entry.delete('onOverflow')
			}
			task['inputRevision'] = snapshot.revision
			for key in ['provider', 'prompt', 'contextDigest', 'policyDigest'] {
				task[key] = field(entry, key)
			}
			for key in ['modelId', 'thinkingLevel', 'runThinkingLevel', 'includeTools', 'allowToolCalls', 'toolCallLimit', 'retainToolResults',
				'allowToolSearch', 'toolSearchDigest', 'includeSavedTools', 'saveToolMatches'] {
				if key in entry {
					task[key] = field(entry, key)
					entry.delete(key)
				}
			}
			if 'wakeAt' in entry || 'waitForRelease' in entry {
				hold_generation(mut entry, mut task, time.now().unix_milli())!
			} else if 'afterTaskId' in entry {
				queue_follow_up(root, product, snapshot, summary, mut entry, mut task)!
			} else {
				entry['role'] = 'user'
				entry['message'] = field(entry, 'prompt')
			}
			entry.delete('prompt')
		} else {
			for key in ['skill', 'target', 'hash'] {
				task[key] = field(entry, key)
			}
		}
		update_queue(root, product, mut summary, task)!
		put['task-' + id] = task
		return
	}
	id := str_field(entry, 'taskId')
	mut task := stored_task(snapshot, id)!
	if str_field(task, 'actor') != str_field(entry, 'actor')
		|| str_field(task, 'status') !in ['sleeping', 'pending', 'running'] {
		return error('Cannot abort Vroom task')
	}
	if pending_reset(summary, task)! { discard_reset(mut summary, mut task) }
	archive_prefix(task, snapshot.revision, true, false, mut put)!
	if 'preview' in task {
		entry['interrupted'] = field(task, 'preview')
		task.delete('preview')
	}
	task.delete('lease')
	task.delete('retry')
	task.delete('providerRequestId')
	task.delete('providerTicket')
	task.delete('deferred')
	clear_tool_progress(mut task)
	clear_sleep(mut task)
	task.delete('waitingFor')
	task.delete('readyRevision')
	task.delete('readyReset')
	task.delete('resumePending')
	task['status'] = 'aborted'
	task['updatedAt'] = field(entry, 'at')
	task['leaseUntil'] = i64(0)
	settle_follow_ups(root, product, snapshot, task, mut summary, mut entry, mut put)!
	update_queue(root, product, mut summary, task)!
	put['task-' + id] = task
}

pub fn claim(root string, product string, actor string, id string, task_id string, hooks GenerationHooks) !json2.Any {
	return checkpoint(root, product, actor, id, task_id, .claim, '', {}, false, 0, hooks)!
}

pub fn complete(root string, product string, actor string, id string, task_id string, lease string,
	result map[string]json2.Any) !json2.Any {
	// The durable receipt contains counts and a revision only. Persisting
	// evidence would let a later reader bypass current catalog permissions.
	if result.len != 4 || !valid_digest(str_field(result, 'digest')) {
		return error('Invalid Vroom task result')
	}
	for name in ['evidenceCount', 'bytes', 'omitted'] {
		number(field(result, name))!
	}
	return checkpoint(root, product, actor, id, task_id, .complete, lease, result, false, 0)!
}

pub fn fail(root string, product string, actor string, id string, task_id string, lease string,
	retryable bool, hooks GenerationHooks) !json2.Any {
	return checkpoint(root, product, actor, id, task_id, .fail, lease, {}, retryable, 0, hooks)!
}

enum Operation {
	decline
	claim
	complete
	preview
	thinking
	tool_partial
	tool_intent
	tool_result
	respond
	fail
	provider_error
	overflow
	deferred
	interrupt
}

// Claim and settlement can race unrelated appends. Retry only the metadata
// transaction, never execute a skill inside this loop. A fresh lease fences
// every previous worker. A crash consumes one approved attempt.
fn checkpoint(root string, product string, actor string, id string, task_id string, operation Operation,
	lease string, result map[string]json2.Any, retryable bool, clock_ms i64, hooks GenerationHooks) !json2.Any {
	clock := fn [clock_ms] () i64 {
		if clock_ms != 0 { return clock_ms }
		return time.now().unix_milli()
	}
	return checkpoint_at(root, product, actor, id, task_id, operation, lease, result, retryable,
		clock, hooks)!
}

fn checkpoint_at(root string, product string, actor string, id string, task_id string, operation Operation,
	lease string, result map[string]json2.Any, retryable bool, clock fn () i64, hooks GenerationHooks) !json2.Any {
	validate_scope(product)!
	validate_actor(actor)!
	validate_id(id)!
	validate_id(task_id)!
	key := 'task-' + task_id
	mut names := ['summary', key]
	failure := operation in [.provider_error, .interrupt, .overflow]
	route := contracts.attempt_meter(operation in [.respond, .tool_intent], failure, 'attemptUsage' in result)
	meter := match route {
		0 { '' }
		1 { meter_key(actor.all_after('@'))! }
		2 { 'failed-' + meter_key(actor.all_after('@'))! }
		else { return error('Invalid attempt outcome') }
	}
	item := if route == 2 { field(result, 'attemptUsage').as_map() } else { result }
	if meter != '' { names << [meter, 'models-' + meter] }
	for _ in 0 .. 8 {
		snapshot := chord.select_docs(root, product, id, names)!
		mut summary := checked_summary(snapshot, product)!
		mut task := stored_task(snapshot, task_id)!
		owner := str_field(task, 'actor') == actor
		status := str_field(task, 'status')
		attempt := number(field(task, 'attempt'))!
		now := clock()
		mut guarded_until := i64(0)
		mut action := operation.str()
		mut wake := ''
		if operation == .decline {
			if !owner || 'readyRevision' !in task || digest(task) != digest(result) {
				return error('Vroom follow-up changed')
			}
			follow_up_inbox(task)!
			task.delete('waitingFor')
			task.delete('readyRevision')
			task.delete('readyReset')
			task['status'] = 'failed'
			task['reason'] = 'declined'
			action = 'fail'
		} else if operation == .claim {
			if 'waitingFor' in task { return error('Vroom follow-up not placed') }
			mut decision := 0
			if status == 'sleeping' {
				decision, wake = generation_sleep_decision(task, owner, now)!
				if decision == 1 {
					// Validate the actor, worker and original input before
					// committing the prompt to searchable room history.
					if !hooks.authorize(task)! {
						decision = 2
						wake = 'declined'
					}
				}
				clear_sleep(mut task)
			} else {
				decision = claim_decision(task, owner, now)!
				// A revoked or remapped job must keep its original budget and lease.
				if 'deferred' in task && decision in [1, 2] && !hooks.authorize(task)! {
					return error('Generation poll no longer approved')
				}
			}
			match decision {
				1 {
					start_attempt(mut task, attempt, now)!
					task['status'] = 'running'
					task['lease'] = rand.uuid_v4()
					guarded_until = lease_deadline(now, str_field(task, 'kind') == 'generation')!
					task['leaseUntil'] = guarded_until
				}
				2 {
					if wake in ['expired', 'declined'] {
						task['status'] = 'failed'
						task['reason'] = if wake == 'expired' { 'release_expired' } else { 'declined' }
					} else if 'retryPolicy' in task {
						schedule_generation(mut task, now, true, true, 0)!
					} else {
						task['status'] = 'failed'
						task['reason'] = 'restart_limit'
					}
					action = 'fail'
				}
				3 { return task }
				else { return error('Vroom task unavailable') }
			}
		} else {
			guarded_until = check_task_lease(task, actor, lease, now)!
			if failure {
				if route == 2 {
					name := str_field(item, 'model')
					if !contracts.attempt_matches('modelId' in task, name == str_field(task, 'modelId'),
						'preview' in task, name == str_field(field(task, 'preview').as_map(), 'model'),
						'toolIntent' in task, name == str_field(field(task, 'toolIntent').as_map(), 'model')) {
						return error('Attempt model changed')
					}
				}
				if str_field(task, 'kind') != 'generation' {
					return error('Wrong failure type for Vroom task')
				}
				action = 'fail'
			}
			if operation in [.preview, .respond] && !progress_matches(task, result, operation == .respond) {
				return error('Invalid Vroom generation progress')
			}
			if operation == .thinking {
				if str_field(task, 'kind') != 'generation' || 'streamThinking' in task
					|| 'preview' in task || 'toolPartial' in task || 'deferred' in task
					|| str_field(task, 'runThinkingLevel') in ['', 'off'] {
					return error('Unexpected thinking status')
				}
				action = 'preview'
			} else if operation == .tool_partial {
				save_prefix(mut task, result)!
				action = 'preview'
			} else if operation in [.tool_intent, .tool_result] {
				if operation == .tool_intent { finish_prefix(mut task, result)! }
				save_tool_progress(mut task, operation, result, now)!
			} else if operation == .deferred {
				if !contracts.handle_transition('deferred' in task, 'providerTicket' in task,
					'providerTicket' in result, 'modelId' in task) {
					return error('Deferred job mode changed')
				}
				schedule_poll(mut task, now, number(field(result, 'delayMs'))!)!
				if str_field(task, 'status') == 'failed' {
					action = 'fail'
				} else if 'providerTicket' in result {
					task['providerTicket'] = field(result, 'providerTicket')
				}
			} else if operation == .preview {
				task['preview'] = result
			} else if operation in [.complete, .respond] {
				if !contracts.durable_completion(str_field(task, 'kind'), action) {
					return error('Wrong result type for Vroom task')
				}
				task['status'] = 'completed'
				mut metadata := result.clone()
				// Keep the final text on the immutable response entry.
				if operation == .respond { metadata.delete('text') }
				task['result'] = metadata
			} else if operation == .overflow {
				task['status'] = 'failed'
				task['reason'] = 'context_overflow'
				if 'preview' !in task && hooks.overflow_review(task)
					&& overflow_chain(root, product, id, snapshot.revision + 1, task) {
					task['overflowReview'] = true
				}
			} else if 'retryPolicy' in task && (operation != .fail || retryable) {
				hint := if operation == .provider_error && 'retryAfterMs' in result {
					number(field(result, 'retryAfterMs'))!
				} else { 0 }
				schedule_generation(mut task, now, retryable, operation == .interrupt, hint)!
			} else if operation == .provider_error && 'retryAfterMs' in result {
				// A legacy immediate retry cannot honor a required wait.
				task['status'] = 'failed'
				task['reason'] = 'model_error'
			} else if contracts.durable_retry(retryable, attempt) {
				task['status'] = 'pending'
			} else {
				task['status'] = 'failed'
				task['reason'] = if retryable { 'retry_limit' } else { 'declined' }
			}
		}
		if contracts.live_keep(operation == .thinking, 'streamThinking' in task,
			operation == .preview, operation == .tool_partial) {
			task['streamThinking'] = true
		} else {
			task.delete('streamThinking')
		}
		reset := take_reset(operation, mut summary, mut task)!
		if operation != .tool_partial && 'toolPartial' in task {
			if operation !in [.claim, .interrupt, .fail, .provider_error] { return error(invalid_partial) }
			task.delete('toolPartial')
		}
		if str_field(task, 'status') != 'running' {
			task.delete('lease')
			task['leaseUntil'] = i64(0)
		}
		if str_field(task, 'status') !in ['running', 'pending'] {
			task.delete('providerRequestId')
			task.delete('providerTicket')
			task.delete('deferred')
			if !('retainToolResults' in task && 'overflowReview' in task) {
				clear_tool_progress(mut task)
			}
		}
		at := timestamp()
		task['updatedAt'] = at
		mut entry := {
			'action':    json2.Any(action)
			'actor':     json2.Any(actor)
			'requestId': json2.Any(rand.uuid_v4())
			'at':        json2.Any(at)
			'taskId':    json2.Any(task_id)
			'status':    field(task, 'status')
			'attempt':   field(task, 'attempt')
		}
		if operation != .preview && 'preview' in task {
			// Preserve only a previously released prefix. Revocation and
			// rejected results clear the live view without an extra copy.
			if operation == .claim || (action == 'fail' && retryable) {
				entry['interrupted'] = field(task, 'preview')
			}
			task.delete('preview')
		}
		if operation == .respond {
			entry['role'] = 'assistant'
			// A metered length stop with no output still settles and charges
			// exactly once. It has no text ordinal or addressable message.
			if str_field(result, 'text') != '' { entry['message'] = field(result, 'text') }
			entry['model'] = field(result, 'model')
			entry['provider'] = field(task, 'provider')
		}
		if wake in ['expired', 'time', 'signal'] { entry['wake'] = wake }
		if action == 'claim' && wake in ['time', 'signal'] {
			// Keep the clock used by the claim decision. A later wall clock
			// or the formatted write time cannot establish when it fired.
			if wake == 'time' { entry['activatedAt'] = now }
			entry['action'] = 'generate'
			entry['role'] = 'user'
			entry['provider'] = field(task, 'provider')
			entry['message'] = field(task, 'prompt')
		}
		if action == 'deferred' { entry['pollAt'] = field(field(task, 'deferred').as_map(), 'at') }
		if action == 'claim' && 'deferred' in task { entry['poll'] = true }
		if 'result' in task { entry['result'] = field(task, 'result') }
		if 'reason' in task { entry['reason'] = field(task, 'reason') }
		if 'retry' in task { entry['retry'] = field(task, 'retry') }
		mut put := {key: json2.Any(task)}
		archive_prefix(field(snapshot.docs, key).as_map(), snapshot.revision,
			operation == .claim || action == 'fail', operation == .tool_intent, mut put)!
		if reset !in [1, 2] {
			settle_follow_ups(root, product, snapshot, task, mut summary, mut entry, mut put)!
		}
		update_queue(root, product, mut summary, task)!
		// Retry a raced meter update against the same snapshot as the task.
		if meter != '' { put_usage(snapshot, meter, str_field(task, 'provider'), item, mut put)! }
		// The revision check protects lease identity. Time can still pass
		// waiting for the writer. Check the original deadline even when
		// this update would clear or extend it.
		guard := fn [guarded_until, clock] () ! {
			if guarded_until != 0 && contracts.lease_window(guarded_until, clock()) != 1 {
				return error('Vroom task lease lost')
			}
		}
		intent := hooks.cancel_intent(snapshot, actor, task_id, action, str_field(task, 'reason'))!
		committed := commit_checkpoint(root, product, snapshot, reset, mut summary, mut entry,
			mut put, guard, intent) or {
			if err.msg() == 'Revision conflict' { continue }
			return err
		}
		previous := field(snapshot.docs, key).as_map()
		replaced := 'providerTicket' in previous
			&& str_field(previous, 'providerTicket') != str_field(task, 'providerTicket')
		if contracts.handle_retire(!committed.duplicate, replaced, intent.item != '', false) {
			hooks.retire(product, id, previous)
		}
		if !committed.duplicate { hooks.deliver_cancel(root, product, id, intent) }
		return task
	}
	return error('Revision conflict')
}

fn commit_checkpoint(root string, product string, snapshot chord.Snapshot, reset int,
	mut summary map[string]json2.Any, mut entry map[string]json2.Any, mut put map[string]json2.Any,
	guard fn () !, intent chord.DeliveryIntent) !chord.Receipt {
	if reset in [1, 2] {
		if intent.item != '' { return error(bad_reset) }
		return commit_reset(root, product, snapshot, reset, mut summary, mut entry, mut put, guard)!
	}
	return commit_entry_checked(root, product, digest(entry), snapshot.revision,
		mut summary, mut entry, mut put, guard, intent)!
}
