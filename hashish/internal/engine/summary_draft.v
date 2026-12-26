module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.extensions
import hashish.internal.model { ModelFailure, str_field }
import hashish.internal.schema
import time
import json2

fn can_draft(skills map[string]string) bool {
	return contracts.summary_draft_access('vroom.read' in skills, 'vroom.write' in skills,
		'vroom.context' in skills, 'vroom.run' in skills, 'vroom.generate' in skills)
}

// Drafts run synchronously without a shared task, polling or tool sessions.
fn (h Harness) summary_providers(host Host, skills map[string]string) []json2.Any {
	mut offers := []json2.Any{}
	if !can_draft(skills) { return offers }
	for provider in h.model_providers(host.actor) {
		name := str_field(provider.as_map(), 'name')
		worker := h.broker.skills[name].worker
		if worker.max_polls != 0 { continue }
		mut offer := provider.as_map().clone()
		if policy := schema.retry_policy(worker.retry) {
			if policy.enabled && policy.limit > 0 {
				offer['draftRetry'] = {
					'maxRetries':      json2.Any(policy.limit)
					'baseDelayMs':     policy.base_ms
					'maxAgentDelayMs': policy.cap_ms
				}
			}
		}
		offers << json2.Any(offer)
	}
	return offers
}

fn (h Harness) authorize_draft(host Host, skills map[string]string, choice TurnChoice) ! {
	if !can_draft(skills) || !h.model_allowed(host.actor, choice.provider) {
		return error('Summary provider unavailable')
	}
	worker := h.broker.skills[choice.provider].worker
	if worker.max_polls != 0 || !worker.allows_thinking(choice.model_id, choice.thinking) {
		return error('Invalid summary model selection')
	}
}

fn (h Harness) draft_summary(host Host, skills map[string]string, args map[string]json2.Any) !json2.Any {
	choice := turn_choice(args)
	h.authorize_draft(host, skills, choice)!
	guard := fn [h, host, choice] () ! {
		current := h.summary_authority(host, true)!
		access := current.grants(host.user, host.actor)!
		current.authorize_draft(host, current.map_skills(host.actor, access.workflow_only), choice)!
	}
	invoke := h.summary_invocation(host, choice)
	retries := durable.SummaryRetry{
		approved:  h.broker.skills[choice.provider].worker.retry
		scheduled: fn [host] () ! {
			host.trace.event(host.actor, 'vroom.summary_retry', '', 'success', time.new_stopwatch())!
		}
	}
	return durable.draft_summary_with_policy(h.root, h.broker.product_id, host.actor + '@' + host.user,
		h.broker.pin, args, guard, invoke, retries)!
}

fn (h Harness) summary_invocation(host Host, choice TurnChoice) fn (map[string]json2.Any) !json2.Any {
	return fn [h, host, choice] (input map[string]json2.Any) !json2.Any {
		span := host.trace.start(host.actor, 'vroom.summary_inference', '')!
		// Do not publish even a single intermediate token on a room stream.
		worker_host := Host{
			...host
			model_turn:  true
			model_poll:  false
			preview:     extensions.ignore_preview
			first_delta: extensions.ignore_delta
			stream_observer: extensions.StreamObserver{}
		}
		reply := h.invoke(worker_host, choice.provider, input) or {
			span.finish('failure')!
			if err is ModelFailure { return err }
			return error('Summary provider unavailable')
		}
		span.finish('success')!
		return reply
	}
}
