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

fn (h Harness) pressure(worker extensions.Manifest, id string, revision int, args map[string]json2.Any) !durable.ContextPressure {
	return durable.context_pressure(h.root, h.broker.product_id, id, revision, str_field(args, 'prompt'),
		worker.context_window, durable.CompactionPolicy{
		reserve_tokens:     worker.compaction.reserve
		keep_recent_tokens: worker.compaction.keep
		background_tokens:  worker.compaction.background
	})
}

// Enforce on the host even if the client skipped the preview. A replay
// uses its original snapshot, never messages written after submission.
fn (h Harness) check_pressure(worker extensions.Manifest, id string, revision int, args map[string]json2.Any) ! {
	if worker.compaction.reserve == 0 { return }
	if h.pressure(worker, id, revision, args)!.status == 'blocking' {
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
	result := h.pressure(worker, id, revision, args)!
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
	view['product'] = product
	view['id'] = id
	view['revision'] = revision
	view['provider'] = choice.provider
	view['status'] = result.status
	view['historyTokens'] = result.history_tokens
	view['promptTokens'] = result.prompt_tokens
	view['estimatedTokens'] = result.estimated_tokens
	view['through'] = result.through
	view['previousThrough'] = result.previous_through
	view['total'] = result.total
	return view
}
