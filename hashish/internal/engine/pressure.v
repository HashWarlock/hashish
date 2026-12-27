module engine

import hashish.internal.chord
import hashish.internal.durable
import hashish.internal.extensions
import hashish.internal.model { field, str_field }
import json2

const review_required = 'Review older messages before sending'

fn pressure_offer(worker extensions.Manifest) map[string]json2.Any {
	return {
		'contextWindow':    json2.Any(worker.context_window)
		'reserveTokens':    json2.Any(worker.compaction.reserve)
		'keepRecentTokens': json2.Any(worker.compaction.keep)
		'backgroundTokens': json2.Any(worker.compaction.background)
	}
}

fn (h Harness) pressure(worker extensions.Manifest, id string, revision int, args map[string]json2.Any,
	policy durable.CompactionPolicy) !durable.ContextPressure {
	return durable.context_pressure(h.root, h.broker.product_id, id, revision, str_field(args, 'prompt'),
		worker.context_window, policy)!
}

// Enforce on the host even if the client skipped the preview. A replay
// uses its original snapshot, never messages written after submission.
fn (h Harness) check_pressure(worker extensions.Manifest, id string, revision int, args map[string]json2.Any) ! {
	policy, _ := h.room_budget(worker, turn_choice(args), id, revision)!
	if !policy.enabled { return }
	if h.pressure(worker, id, revision, args, policy)!.status == 'blocking' {
		return error(review_required)
	}
}

// Release only counts for the current revision. No prompt, message,
// actor, attachment, or private summary draft is part of this response.
fn (h Harness) preview_pressure(host Host, skills map[string]string, args map[string]json2.Any) !json2.Any {
	choice := turn_choice(args)
	if args.keys().any(it !in ['id', 'revision', 'provider', 'prompt', 'modelId', 'thinkingLevel',
		'runThinkingLevel']) || !can_draft(skills) || !h.approved_model(host.actor, choice) {
		return error('Invalid context pressure request')
	}
	worker := h.broker.skills[choice.provider].worker
	if worker.compaction.reserve == 0 { return error('Context pressure unavailable') }
	product := h.broker.product_id
	id := str_field(args, 'id')
	revision := field(args, 'revision').int()
	policy, profile := h.room_budget(worker, choice, id, revision)!
	// Manual mode still shows the same measured history. It cannot
	// trigger automatic summaries or an automatic overflow retry.
	result := h.pressure(worker, id, revision, args, durable.CompactionPolicy{
		...policy
		enabled: true
	})!
	current := h.summary_authority(host, true)!
	access := current.grants(host.user, host.actor)!
	if !can_draft(current.map_skills(host.actor, access.workflow_only))
		|| !current.approved_model(host.actor, choice) {
		return error('Context pressure access changed')
	}
	if chord.select_docs(h.root, product, id, ['summary'])!.revision != revision {
		return error('Revision conflict')
	}
	mut view := pressure_offer(worker)
	if worker.budgets.len > 0 {
		view['modelId'] = choice.model_id
		view['profile'] = profile
		view['enabled'] = policy.enabled
		view['reserveTokens'] = policy.reserve_tokens
		view['keepRecentTokens'] = policy.keep_recent_tokens
		view['backgroundTokens'] = policy.background_tokens
	}
	view['product'] = product
	view['id'] = id
	view['revision'] = revision
	view['provider'] = choice.provider
	view['status'] = if policy.enabled { result.status } else { 'ready' }
	view['historyTokens'] = result.history_tokens
	view['promptTokens'] = result.prompt_tokens
	view['estimatedTokens'] = result.estimated_tokens
	view['through'] = result.through
	view['previousThrough'] = result.previous_through
	view['total'] = result.total
	return view
}
