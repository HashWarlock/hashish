module engine

import hashish.internal.durable
import hashish.internal.model { Graph, str_field }
import hashish.internal.vroom
import json2

// A provider's ability to draft privately never implies permission to post
// that draft. The host and the caller must opt in to this specific route.
fn (h Harness) auto_compact(host Host, args map[string]json2.Any) !json2.Any {
	choice := turn_choice(args)
	worker := h.broker.skills[choice.provider].worker
	if !worker.allow_auto_compact || worker.max_polls != 0 {
		return error('Automatic compaction unavailable')
	}
	guard := fn [h, host, choice] () ! {
		current := h.summary_authority(host, true)!
		access := current.grants(host.user, host.actor)!
		if !can_draft(current.map_skills(host.actor, access.workflow_only))
			|| !current.approved_model(host.actor, choice)
			|| !current.broker.skills[choice.provider].worker.allow_auto_compact {
			return error('Automatic compaction access changed')
		}
	}
	packet := fn [h, host] (room map[string]json2.Any) !string {
		current := host.open(h.root, false)!
		view := current.view(host.actor, Graph{})!
		return str_field(vroom.packet(view, room, 32768)!.as_map(), 'digest')
	}
	return durable.auto_compact(h.root, h.broker.product_id, host.actor + '@' + host.user, args,
		durable.AutoSummary{
			allowed:        worker.allow_auto_compact
			pin:            h.broker.pin
			context_window: worker.context_window
			policy:         durable.CompactionPolicy{
				reserve_tokens:     worker.compaction.reserve
				keep_recent_tokens: worker.compaction.keep
				background_tokens:  worker.compaction.background
			}
			retry:          worker.retry
			guard:          guard
			packet:         packet
			invoke:         h.summary_invocation(host, choice)
		})
}
