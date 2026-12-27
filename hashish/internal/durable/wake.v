module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, registry_entries, str_field }
import hashish.internal.schema
import json2
import time

// A product can only release a generation it already owns. Never accept
// a caller-supplied signal name, key, delivery time or arbitrary value.
fn generation_release_token() !SignalToken {
	return define_signal(SignalDefinition{
		name: 'vroom.release'
		version: 1
		validate: fn (value json2.Any) bool { return value == json2.Any(true) }
	})!
}

fn start_ms(raw json2.Any) !i64 {
	ms, invalid := schema.schema_integer(raw)
	if !contracts.generation_instant(ms, invalid) { return error('Invalid model start or expiry time') }
	return ms
}

// Keep the admission out of the transcript until a worker claims the
// prompt. A reader of the shared room may still inspect the task itself.
fn hold_generation(mut entry map[string]json2.Any, mut task map[string]json2.Any, now i64) ! {
	if 'wakeAt' in entry {
		at := start_ms(field(entry, 'wakeAt'))!
		if at <= now { return error('Expected a future model start or expiry time') }
		task['wakeAt'] = at
	}
	if 'waitForRelease' in entry { task['waitForRelease'] = true }
	entry['action'] = 'hold'
	task['status'] = 'sleeping'
	generation_sleep(task)!
}

fn generation_sleep(task map[string]json2.Any) !TaskGraphState {
	if str_field(task, 'status') != 'sleeping' || str_field(task, 'kind') != 'generation'
		|| number(field(task, 'attempt'))! != 0 || number(field(task, 'leaseUntil'))! != 0
		|| ('waitForRelease' in task && field(task, 'waitForRelease') != json2.Any(true)) {
		return error('Invalid sleeping generation')
	}
	for key in ['afterTaskId', 'waitingFor', 'readyRevision', 'lease', 'retry', 'deferred',
		'providerRequestId', 'providerTicket', 'preview', 'reason', 'result', 'released'] {
		if key in task { return error('Inconsistent sleeping generation') }
	}
	if 'retryPolicy' in task { schema.retry_policy(field(task, 'retryPolicy'))! }
	poll_at(task, 0)!
	id := str_field(task, 'id')
	validate_id(id)!
	mut signals := []TaskGraphSignal{}
	memos := registry_entries(task, 'memos')
	if 'waitForRelease' in task {
		token := generation_release_token()!
		signals << token.key(id)!
		if 'memos' in task {
			saved := read_signal(memos, token, id)!
			if memos.len != 1 || saved.kind != 'value' || saved.value != json2.Any(true) {
				return error('Invalid generation release')
			}
		}
	} else if 'memos' in task {
		return error('Unexpected generation signal')
	}
	state := TaskGraphState{
		status: 'sleeping'
		signals: signals
		until: if 'wakeAt' in task { f64(start_ms(field(task, 'wakeAt'))!) } else { none }
	}
	check_sleep(state, memos)!
	return state
}

fn generation_sleep_decision(task map[string]json2.Any, owner bool, now i64) !(int, string) {
	state := generation_sleep(task)!
	wake := sleep_wake(state, registry_entries(task, 'memos'), f64(now))!
	decision := contracts.generation_wake(owner, state.signals.len > 0, wake.reason == 'signal',
		wake.reason in ['expired', 'time'])
	return decision, wake.reason
}

fn clear_sleep(mut task map[string]json2.Any) {
	task.delete('wakeAt')
	task.delete('waitForRelease')
	task.delete('memos')
}

// Activation retires the one-shot key in the same commit as the lease.
// A later release can only replay its receipt or fail against a closed key.
pub fn release_generation(root string, product string, actor string, args map[string]json2.Any,
	hooks GenerationHooks) !json2.Any {
	return write_attempt(root, product, actor, args, 'release', 0, fn () ! {}, hooks)!
}

fn release_wait(snapshot chord.Snapshot, entry map[string]json2.Any, mut put map[string]json2.Any,
	hooks GenerationHooks) ! {
	id := str_field(entry, 'taskId')
	mut task := stored_task(snapshot, id)!
	if 'waitForRelease' !in task || str_field(task, 'actor') != str_field(entry, 'actor') {
		return error('Generation release unavailable')
	}
	state := generation_sleep(task)!
	if !hooks.authorize(task)! { return error('Held generation changed') }
	target := SignalTarget{ state: state, memos: registry_entries(task, 'memos') }
	delivery := deliver_signal(target, generation_release_token()!, id, json2.Any(true),
		f64(time.now().unix_milli()))!
	if delivery.result != 'delivered' { return error('Generation release closed') }
	task['memos'] = delivery.memos
	task['updatedAt'] = field(entry, 'at')
	put['task-' + id] = task
}

fn public_task(mut task map[string]json2.Any) ! {
	if str_field(task, 'status') == 'sleeping' {
		generation_sleep(task)!
		if 'memos' in task { task['released'] = true }
	}
	task.delete('lease')
	task.delete('resetRequest')
	task.delete('providerRequestId')
	task.delete('providerTicket')
	task.delete('memos')
	clear_tool_progress(mut task)
}
