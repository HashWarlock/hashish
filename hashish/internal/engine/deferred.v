module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, str_field, valid_principal }
import json2
import time

fn (h Harness) generation_hooks(host Host, id string) durable.GenerationHooks {
	return durable.GenerationHooks{
		retire: retire_job
		overflow_review: fn [h, id] (task map[string]json2.Any) bool {
			worker := h.broker.skills[str_field(task, 'provider')].worker
			if !worker.allow_auto_compact || worker.max_polls != 0 { return false }
			revision := field(task, 'inputRevision').int()
			policy, _ := h.room_budget(worker, turn_choice(task), id, revision) or { return false }
			if !policy.enabled { return false }
			pressure := h.pressure(worker, id, revision, task, policy) or { return false }
			return pressure.through > pressure.previous_through
				&& policy.keep_recent_tokens + pressure.prompt_tokens <= 20000
		}
		authorize: fn [h, host, id] (task map[string]json2.Any) !bool {
			provider := str_field(task, 'provider')
			if !h.current_request(host, id, task)! { return false }
			if !h.approved_model(host.actor, turn_choice(task)) { return error('Model activation unavailable') }
			worker := h.broker.skills[provider].worker
			if !same_retry_policy(task, worker.retry) || !same_poll_policy(task, worker.max_polls) {
				return false
			}
			if 'deferred' in task {
				restore_job(h.broker.product_id, id, task, worker) or {
					return error('Deferred job unavailable under the current OS login')
				}
			}
			return true
		}
		cancel_enabled: fn [h] (task map[string]json2.Any) bool {
			skill := h.broker.skills[str_field(task, 'provider')] or { return false }
			return skill.worker.cancel_deferred && h.broker.pin == str_field(task, 'policyDigest')
		}
		cancel: fn [h, host, id] (task map[string]json2.Any, fence i64) bool {
			return h.cancel_deferred(host, id, task, fence)
		}
	}
}

// The durable intent survives denial, a lost acknowledgement or a crash.
// Only a valid receipt for this dispatch retires the delivery.
fn (h Harness) cancel_deferred(host Host, id string, task map[string]json2.Any, fence i64) bool {
	provider := str_field(task, 'provider')
	skill := h.broker.skills[provider] or { return false }
	worker := skill.worker
	if !worker.cancel_deferred { return false }
	span := host.trace.start(host.actor, 'vroom.cancel_deferred', '') or { return false }
	if h.broker.pin != str_field(task, 'policyDigest') || !h.approved_model(host.actor, turn_choice(task))
		|| !same_retry_policy(task, worker.retry)
		|| !same_poll_policy(task, worker.max_polls)
		|| !contracts.extension_scope(valid_principal(host.user), host.user == host.trace.user,
			worker.name, skill.steps.len == 1 && skill.steps[0] == worker.name) {
		span.finish('denied') or {}
		return false
	}
	h.verify_release(host, id, task) or {
		span.finish('denied') or {}
		return false
	}
	stored := restore_job(h.broker.product_id, id, task, worker) or {
		span.finish('failure') or {}
		return false
	}
	if stored != '' {
		h.verify_release(host, id, task) or {
			span.finish('denied') or {}
			return false
		}
	}
	if contracts.lease_window(fence, time.now().unix_milli()) != 1 {
		span.finish('failure') or {}
		return false
	}
	worker.cancel_job(str_field(task, 'providerRequestId'), str_field(task, 'modelId'), stored) or {
		span.finish('failure') or {}
		return false
	}
	span.finish('success') or {}
	return true
}
