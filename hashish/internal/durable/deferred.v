module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.schema { schema_integer }
import json2
import rand
import time

// Store the deadline and the operands that produced it. No opaque provider
// handle, URL, token or response body belongs in a Vroom checkpoint.
pub fn defer_generation(root string, product string, actor string, id string, task_id string,
	lease string, delay_ms int, hooks GenerationHooks) !json2.Any {
	return defer_with_ticket(root, product, actor, id, task_id, lease, delay_ms, '', hooks)!
}

// The credential stays in the OS keystore. Only this attempt's private,
// host-generated slot may be committed under the live lease.
pub fn defer_with_ticket(root string, product string, actor string, id string, task_id string,
	lease string, delay_ms int, ticket string, hooks GenerationHooks) !json2.Any {
	mut result := {'delayMs': json2.Any(delay_ms)}
	if ticket != '' {
		validate_id(ticket)!
		result['providerTicket'] = ticket
	}
	return checkpoint(root, product, actor, id, task_id, .deferred, lease, result, false, 0, hooks)!
}

fn poll_limit(value json2.Any) !int {
	limit := number(value)!
	if !contracts.poll_available(0, limit) { return error('Invalid generation poll limit') }
	return limit
}

fn poll_time(value json2.Any) !i64 {
	ms, invalid := schema_integer(value)
	if invalid != 0 || ms < 0 || ms > 9007199254740991 { return error('Invalid poll timestamp') }
	return ms
}

fn poll_at(task map[string]json2.Any, attempt int) !i64 {
	has_job := 'providerRequestId' in task
	if 'providerTicket' in task {
		if !has_job || 'deferred' !in task || 'modelId' !in task {
			return error('Inconsistent deferred ticket')
		}
		validate_id(str_field(task, 'providerTicket'))!
	}
	if 'maxPolls' !in task {
		if has_job || 'deferred' in task { return error('Unapproved poll checkpoint') }
		return 0
	}
	limit := poll_limit(field(task, 'maxPolls'))!
	if 'retryPolicy' !in task || str_field(task, 'kind') != 'generation' {
		return error('Invalid polling policy')
	}
	status := str_field(task, 'status')
	if has_job != (attempt > 0 && status in ['pending', 'running']) {
		return error('Inconsistent poll identity')
	}
	if has_job { validate_id(str_field(task, 'providerRequestId'))! }
	if 'deferred' !in task { return 0 }
	saved := field(task, 'deferred').as_map()
	used := number(field(saved, 'count'))!
	previous := poll_time(field(saved, 'previousAt'))!
	deadline := poll_time(field(saved, 'at'))!
	if !has_job || 'waitingFor' in task || saved.len != 5 || deadline == 0
		|| used > limit || (status == 'pending' && used == limit)
		|| (used == 0 && (status == 'running' || 'retry' in task || previous != 0))
		|| deadline != contracts.poll_deadline(poll_time(field(saved, 'from'))!, previous,
			number(field(saved, 'delayMs'))!) {
		return error('Invalid deferred generation checkpoint')
	}
	return deadline
}

// A room-scoped task ID comes from the client. A polling worker must
// never use that value to look up a provider job shared across rooms.
// Mint a host ID once, inside the initial claim, and retain it on retry.
fn start_attempt(mut task map[string]json2.Any, attempt int, now i64) ! {
	// The resumed request completes the attempt that overflowed. A later
	// transient error still consumes the original retry budget.
	if 'resumePending' in task {
		task.delete('resumePending')
		return
	}
	polling := 'deferred' in task
	retrying := 'retry' in task
	next := contracts.generation_attempt(attempt, polling, retrying)
	if next == 0 { return error('Invalid task attempt') }
	if 'allowToolCalls' in task && attempt == 0 { task['toolRequestId'] = rand.uuid_v4() }
	if 'maxPolls' in task && attempt == 0 { task['providerRequestId'] = rand.uuid_v4() }
	if polling {
		mut poll := field(task, 'deferred').as_map().clone()
		used := number(field(poll, 'count'))!
		if !contracts.poll_available(used, poll_limit(field(task, 'maxPolls'))!) {
			return error('Generation poll budget exhausted')
		}
		poll['count'] = used + 1
		// The interrupted poll resumes at the end of its retry backoff.
		if retrying {
			poll['from'] = now
			poll['at'] = now
			poll['previousAt'] = 0
			poll['delayMs'] = 0
		}
		task['deferred'] = poll
	}
	task.delete('retry')
	task['attempt'] = next
}

fn poll_exhausted(mut task map[string]json2.Any) !bool {
	if 'deferred' !in task { return false }
	used := number(field(field(task, 'deferred').as_map(), 'count'))!
	if contracts.poll_available(used, poll_limit(field(task, 'maxPolls'))!) { return false }
	task['status'] = 'failed'
	task['reason'] = 'poll_limit'
	return true
}

fn schedule_poll(mut task map[string]json2.Any, now i64, delay_ms int) ! {
	if 'maxPolls' !in task || 'preview' in task || 'retry' in task || delay_ms > 600000 {
		return error('Invalid generation deferral')
	}
	previous := poll_at(task, number(field(task, 'attempt'))!)!
	if poll_exhausted(mut task)! { return }
	count := if previous > 0 { field(field(task, 'deferred').as_map(), 'count').int() } else { 0 }
	at := contracts.poll_deadline(now, previous, delay_ms)
	if at == 0 { return error('Generation poll timestamp out of range') }
	task['status'] = 'pending'
	task['deferred'] = {
		'from':       json2.Any(now)
		'previousAt': previous
		'delayMs':    delay_ms
		'at':         at
		'count':      count
	}
}

// The engine revalidates approval before delivering any cancellation.
@[params]
pub struct GenerationHooks {
pub:
	overflow_review fn (map[string]json2.Any) bool = fn (_ map[string]json2.Any) bool { return false }
	authorize fn (map[string]json2.Any) !bool = fn (_ map[string]json2.Any) !bool { return true }
	retire fn (string, string, map[string]json2.Any) = fn (_ string, _ string, _ map[string]json2.Any) {}
	cancel_enabled fn (map[string]json2.Any) bool = fn (_ map[string]json2.Any) bool { return false }
	cancel fn (map[string]json2.Any, i64) bool = fn (_ map[string]json2.Any, _ i64) bool { return false }
}

// Recheck the fence after rebuilding potentially slow context and access
// grants. A later abort still has a separate fence at publication.
pub fn check_generation_lease(root string, product string, actor string, id string, task_id string, lease string) ! {
	validate_scope(product)!
	validate_id(id)!
	validate_id(task_id)!
	snapshot := chord.select_docs(root, product, id, ['summary', 'task-' + task_id])!
	checked_summary(snapshot, product)!
	task := stored_task(snapshot, task_id)!
	if str_field(task, 'kind') != 'generation' { return error('Vroom task lease lost') }
	check_task_lease(task, actor, lease, time.now().unix_milli())!
}
