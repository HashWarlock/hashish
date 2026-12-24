module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { str_field, valid_principal }
import json2

// Cleanup is best effort. A missing grant, stale pin, broken adapter or
// telemetry failure must never undo a committed local cancellation.
fn (h Harness) generation_hooks(host Host, id string) durable.GenerationHooks {
	return durable.GenerationHooks{
		cancel: fn [h, host, id] (task map[string]json2.Any) {
			h.cancel_deferred(host, id, task)
		}
	}
}

fn (h Harness) cancel_deferred(host Host, id string, task map[string]json2.Any) {
	provider := str_field(task, 'provider')
	skill := h.broker.skills[provider] or { return }
	worker := skill.worker
	if !worker.cancel_deferred { return }
	span := host.trace.start(host.actor, 'vroom.cancel_deferred', '') or { return }
	if h.broker.pin != str_field(task, 'policyDigest') || !h.model_allowed(host.actor, provider)
		|| !same_retry_policy(task, worker.retry)
		|| !same_poll_policy(task, worker.max_polls)
		|| !contracts.extension_scope(valid_principal(host.user), host.user == host.trace.user,
			worker.name, skill.steps.len == 1 && skill.steps[0] == worker.name) {
		span.finish('denied') or {}
		return
	}
	h.verify_release(host, id, task) or {
		span.finish('denied') or {}
		return
	}
	worker.cancel(str_field(task, 'providerRequestId')) or {
		span.finish('failure') or {}
		return
	}
	span.finish('success') or {}
}
