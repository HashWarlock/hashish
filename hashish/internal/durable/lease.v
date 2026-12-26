module durable

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.schema { schema_integer }
import json2

// All lease writers use the same portable millisecond bounds as retries.
fn lease_deadline(now i64, generation bool) !i64 {
	until := contracts.retry_deadline(now, contracts.durable_lease(generation))
	if until == 0 { return error('Vroom lease deadline out of range') }
	return until
}

fn draft_fence(record map[string]json2.Any, now i64) !(int, i64) {
	validate_id(str_field(record, 'lease'))!
	until, invalid := schema_integer(field(record, 'until'))
	state := contracts.lease_window(until, now)
	if invalid != 0 || state < 0 { return error('Invalid summary lease checkpoint') }
	return state, until
}

// Decode the stored value before comparing times. A missing or malformed
// deadline must never turn into zero and grant a replacement lease.
fn task_fence(task map[string]json2.Any, attempt int, now i64) !(int, i64) {
	until, invalid := schema_integer(field(task, 'leaseUntil'))
	if invalid != 0 { return error('Invalid Vroom lease deadline') }
	if 'lease' in task { validate_id(str_field(task, 'lease'))! }
	state := contracts.lease_state(str_field(task, 'status') == 'running', attempt,
		'lease' in task, until, now)
	if state < 0 { return error('Invalid Vroom lease checkpoint') }
	return state, until
}

fn check_task_lease(task map[string]json2.Any, actor string, lease string, now i64) !i64 {
	state, until := task_fence(task, number(field(task, 'attempt'))!, now)!
	if !contracts.durable_settle(str_field(task, 'actor') == actor,
		str_field(task, 'status') == 'running', lease != '' && str_field(task, 'lease') == lease,
		state == 1) {
		return error('Vroom task lease lost')
	}
	return until
}
