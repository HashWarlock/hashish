module durable

import hashish.internal.contracts
import hashish.internal.model { ModelFailure, field, str_field }
import hashish.internal.schema
import json2

// Only trusted model adapters call this function. Neither a diagnostic nor
// a raw response is a retry request. The status itself stays out of storage.
pub fn model_failed(root string, product string, actor string, id string, task_id string,
	lease string, failure ModelFailure, hooks GenerationHooks) !json2.Any {
	if failure.context_overflow {
		if failure.interrupted || !failure.provider_limit || (failure.http_status !in [400, 413]
			&& !contracts.retry_http(failure.http_status, false)) {
			return error('Ambiguous context overflow')
		}
		return checkpoint(root, product, actor, id, task_id, .overflow, lease, {}, false, 0, hooks)!
	}
	if failure.interrupted && (failure.http_status != 0 || failure.provider_limit) {
		return error('Ambiguous model failure')
	}
	operation := if failure.interrupted { Operation.interrupt } else { Operation.provider_error }
	retryable := failure.interrupted || contracts.retry_http(failure.http_status, failure.provider_limit)
	return checkpoint(root, product, actor, id, task_id, operation, lease, {}, retryable, 0, hooks)!
}

fn delay_for(policy schema.RetryPolicy, attempt int) int {
	return contracts.retry_delay(contracts.retry_factor(attempt), policy.base_ms, policy.cap_ms)
}

// Recompute the wake time rather than trusting an abbreviated or malformed
// checkpoint. The task keeps its reviewed policy across process restarts.
fn retry_at(task map[string]json2.Any, policy schema.RetryPolicy, attempt int) !i64 {
	if 'retry' !in task {
		if attempt != 0 && str_field(task, 'status') == 'pending' && 'deferred' !in task && 'resumePending' !in task {
			return error('Missing generation retry deadline')
		}
		return 0
	}
	retry := field(task, 'retry').as_map()
	start, invalid_start := schema.schema_integer(field(retry, 'from'))
	deadline, invalid_deadline := schema.schema_integer(field(retry, 'at'))
	if retry.len != 3 || str_field(task, 'status') != 'pending'
		|| str_field(retry, 'reason') !in ['interrupted', 'transient']
		|| !contracts.retry_allowed(policy.enabled, true, attempt, policy.limit)
		|| invalid_start != 0 || invalid_deadline != 0 || deadline <= 0
		|| deadline != contracts.retry_deadline(start, delay_for(policy, attempt)) {
		return error('Invalid generation retry deadline')
	}
	return deadline
}

// Discovery and lease acquisition use exactly the same decision. Delayed
// work cannot occupy a queue slot or be started early via a direct call.
fn claim_decision(task map[string]json2.Any, owner bool, now i64) !int {
	status := str_field(task, 'status')
	if status == 'sleeping' {
		decision, _ := generation_sleep_decision(task, owner, now)!
		return decision
	}
	if 'wakeAt' in task || 'waitForRelease' in task || 'memos' in task || 'released' in task {
		return error('Unexpected Vroom sleep state')
	}
	attempt := number(field(task, 'attempt'))!
	expired := now >= field(task, 'leaseUntil').i64()
	wake := poll_at(task, attempt)!
	if 'resumePending' in task {
		if field(task, 'resumePending') != json2.Any(true) || status != 'pending'
			|| attempt < 1 || attempt > 9 || 'retry' in task || 'deferred' in task
			|| 'resumeRequestId' !in task || 'overflowInputRevision' !in task {
			return error('Invalid overflow continuation')
		}
		validate_id(str_field(task, 'resumeRequestId'))!
	}
	if 'retryPolicy' !in task {
		if 'retry' in task { return error('Missing generation retry policy') }
		return contracts.durable_claim(status, owner, expired, attempt - int('resumePending' in task))
	}
	policy := schema.retry_policy(field(task, 'retryPolicy'))!
	if str_field(task, 'kind') != 'generation' || attempt > policy.limit + 1
		|| (attempt > 1 && !policy.enabled) || (status == 'running' && attempt == 0) {
		return error('Invalid scheduled generation attempt')
	}
	deadline := retry_at(task, policy, attempt)!
	return contracts.scheduled_claim(status, owner, expired, now, if deadline > 0 { deadline } else { wake })
}

// Expired workers and interrupted transports pay for the attempt that
// already started. Do not grant another lease in the recovery transaction.
fn schedule_generation(mut task map[string]json2.Any, now i64, retryable bool, interrupted bool) ! {
	policy := schema.retry_policy(field(task, 'retryPolicy'))!
	attempt := number(field(task, 'attempt'))!
	if !contracts.retry_allowed(policy.enabled, retryable, attempt, policy.limit) {
		task['status'] = 'failed'
		task['reason'] = if interrupted { 'interrupted' } else { 'model_error' }
		return
	}
	if poll_exhausted(mut task)! { return }
	deadline := contracts.retry_deadline(now, delay_for(policy, attempt))
	if deadline <= now { return error('Generation retry deadline out of range') }
	task['status'] = 'pending'
	task['retry'] = {
		'from': json2.Any(now)
		'at': json2.Any(deadline)
		'reason': json2.Any(if interrupted { 'interrupted' } else { 'transient' })
	}
}
