module durable

import hashish.internal.contracts
import hashish.internal.model { ModelFailure, field, str_field }
import hashish.internal.schema
import json2

// The host binds provider and actor from its reservation. A generic worker
// failure or a lease lost to a crash has no observable usage.
fn failure_usage(failure ModelFailure) !map[string]json2.Any {
	observation := failure.usage or { return error('Missing attempt usage') }
	decision := contracts.model_failure(failure.http_status, failure.provider_limit,
		failure.interrupted, failure.context_overflow)
	if decision == 0 || (!failure.interrupted && failure.http_status !in 400 .. 600)
		|| (failure.retry_after_ms != 0 && (decision != 2
		|| !contracts.retry_hint_valid(failure.http_status, failure.retry_after_ms)))
		|| !contracts.failure_counts(3, valid_model(observation.model), true, observation.input_tokens,
			observation.output_tokens) {
		return error('Invalid attempt usage')
	}
	return {
		'model':        json2.Any(observation.model)
		'inputTokens':  observation.input_tokens
		'outputTokens': observation.output_tokens
	}
}

// Only trusted model adapters call this function. Neither a diagnostic nor
// a raw response is a retry request. The status itself stays out of storage.
pub fn model_failed(root string, product string, actor string, id string, task_id string,
	lease string, failure ModelFailure, hooks GenerationHooks) !json2.Any {
	decision := contracts.model_failure(failure.http_status, failure.provider_limit,
		failure.interrupted, failure.context_overflow)
	if failure.retry_after_ms != 0 && (decision != 2
		|| !contracts.retry_hint_valid(failure.http_status, failure.retry_after_ms)) {
		return error('Invalid provider delay')
	}
	if decision == 0 {
		if failure.context_overflow { return error('Ambiguous context overflow') }
		return error('Ambiguous model failure')
	}
	mut signal := map[string]json2.Any{}
	if failure.usage != none { signal['attemptUsage'] = failure_usage(failure)! }
	if decision == 4 {
		return checkpoint(root, product, actor, id, task_id, .overflow, lease, signal, false, 0, hooks)!
	}
	operation := if decision == 3 { Operation.interrupt } else { Operation.provider_error }
	retryable := decision in [2, 3]
	if failure.retry_after_ms > 0 { signal['retryAfterMs'] = failure.retry_after_ms }
	return checkpoint(root, product, actor, id, task_id, operation, lease, signal, retryable, 0, hooks)!
}

fn delay_for(policy schema.RetryPolicy, attempt int) int {
	return contracts.retry_delay(contracts.retry_factor(attempt), policy.base_ms, policy.cap_ms)
}

// Keep the original three-field record unless the provider actually
// extended the local backoff. Only the effective wait crosses a checkpoint.
fn retry_record(policy schema.RetryPolicy, attempt int, now i64, at i64, interrupted bool) map[string]json2.Any {
	mut record := {
		'from': json2.Any(now)
		'at': json2.Any(at)
		'reason': json2.Any(if interrupted { 'interrupted' } else { 'transient' })
	}
	if at - now > delay_for(policy, attempt) { record['retryAfterMs'] = at - now }
	return record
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
	present := 'retryAfterMs' in retry
	mut hint := i64(0)
	if present {
		ms, bad := schema.schema_integer(field(retry, 'retryAfterMs'))
		if bad != 0 { return error('Invalid saved retry delay') }
		hint = ms
	}
	delay := contracts.retry_checkpoint_delay(delay_for(policy, attempt), policy.cap_ms,
		hint, present, str_field(retry, 'reason') == 'transient')
	if retry.len != 3 + int(present) || str_field(task, 'status') != 'pending'
		|| str_field(retry, 'reason') !in ['interrupted', 'transient']
		|| !contracts.retry_allowed(policy.enabled, true, attempt, policy.limit)
		|| invalid_start != 0 || invalid_deadline != 0 || deadline <= 0
		|| delay <= 0 || deadline != contracts.retry_deadline(start, delay) {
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
	fence, _ := task_fence(task, attempt, now)!
	expired := fence == 2
	wake := poll_at(task, attempt)!
	generation := str_field(task, 'kind') == 'generation'
	if 'resumePending' in task {
		base := number(field(task, 'overflowInputRevision'))!
		reviewed := field(task, 'resumePending') == json2.Any(true) && base > 0
			&& base < number(field(task, 'inputRevision'))!
		if !contracts.recovery_resume(status == 'pending', generation, attempt, 'retryPolicy' in task,
			'retry' in task, 'deferred' in task, reviewed) {
			return error('Invalid overflow continuation')
		}
		validate_id(str_field(task, 'resumeRequestId'))!
	}
	if 'retryPolicy' !in task {
		if 'retry' in task { return error('Missing generation retry policy') }
		return contracts.durable_claim(status, owner, expired, attempt - int('resumePending' in task))
	}
	policy := schema.retry_policy(field(task, 'retryPolicy'))!
	if !contracts.scheduled_attempt(generation, status == 'running', attempt, policy.enabled, policy.limit) {
		return error('Invalid scheduled generation attempt')
	}
	deadline := retry_at(task, policy, attempt)!
	return contracts.scheduled_claim(status, owner, expired, now, contracts.recovery_deadline(deadline, wake))
}

// Expired workers and interrupted transports pay for the attempt that
// already started. Do not grant another lease in the recovery transaction.
fn schedule_generation(mut task map[string]json2.Any, now i64, retryable bool, interrupted bool, hint_ms int) ! {
	policy := schema.retry_policy(field(task, 'retryPolicy'))!
	attempt := number(field(task, 'attempt'))!
	delay := contracts.provider_wait(delay_for(policy, attempt), policy.cap_ms, hint_ms)
	if delay == 0 || (interrupted && hint_ms != 0)
		|| !contracts.retry_allowed(policy.enabled, retryable, attempt, policy.limit) {
		task['status'] = 'failed'
		task['reason'] = if interrupted { 'interrupted' } else { 'model_error' }
		return
	}
	if poll_exhausted(mut task)! { return }
	deadline := contracts.retry_deadline(now, delay)
	if deadline <= now { return error('Generation retry deadline out of range') }
	task['status'] = 'pending'
	task['retry'] = retry_record(policy, attempt, now, deadline, interrupted)
}
