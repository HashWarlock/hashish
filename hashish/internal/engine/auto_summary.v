module engine

import hashish.internal.durable
import hashish.internal.model { Graph, field, str_field }
import hashish.internal.vroom
import json2

// A provider's ability to draft privately never implies permission to post
// that draft. The host and the caller must opt in to this specific route.
fn (h Harness) auto_compact(host Host, args map[string]json2.Any) !json2.Any {
	hooks := h.automatic_hooks(host, turn_choice(args), str_field(args, 'id'), field(args, 'revision').int())!
	return durable.auto_compact(h.root, h.broker.product_id, host.actor + '@' + host.user, args, hooks)!
}

fn (h Harness) overflow_review(host Host, skills map[string]string, args map[string]json2.Any) !json2.Any {
	if args.len != 3 || !can_draft(skills) { return error('Overflow review unavailable') }
	id := str_field(args, 'id')
	task_id := str_field(args, 'overflowTaskId')
	product := h.broker.product_id
	actor := host.actor + '@' + host.user
	task := durable.task_info(h.root, product, id, task_id)!.as_map()
	if str_field(task, 'actor') != actor || !h.approved_model(host.actor, turn_choice(task)) {
		return error('Overflow review unavailable')
	}
	choice := turn_choice(task)
	input := field(task, 'inputRevision').int()
	hooks := h.automatic_hooks(host, choice, id, input)!
	plan := durable.overflow_plan(h.root, product, actor, id, field(args, 'revision').int(), task_id, hooks)!
	worker := h.broker.skills[choice.provider].worker
	if worker.budgets.len == 0 { return plan }
	_, profile := h.room_budget(worker, choice, id, input)!
	mut result := plan.as_map().clone()
	result['profile'] = profile
	return result
}

fn (h Harness) automatic_hooks(host Host, choice TurnChoice, id string, revision int) !durable.AutoSummary {
	worker := h.broker.skills[choice.provider].worker
	if !worker.allow_auto_compact || worker.max_polls != 0 {
		return error('Automatic compaction unavailable')
	}
	policy, _ := h.room_budget(worker, choice, id, revision)!
	if !policy.enabled { return error('Automatic compaction disabled by policy') }
	guard := fn [h, host, choice] () ! {
		current := h.summary_authority(host, true)!
		access := current.grants(host.user, host.actor)!
		if !can_draft(current.map_skills(host.actor, access.workflow_only))
			|| !current.approved_model(host.actor, choice)
			|| !current.broker.skills[choice.provider].worker.allow_auto_compact {
			return error('Automatic compaction access changed')
		}
	}
	packet := fn [h, host] (room map[string]json2.Any, files []json2.Any) !string {
		current := host.open(h.root, false)!
		if files.len > 0 {
			access := current.grants(host.user, host.actor)!
			current.require_attachment_access(host, current.map_skills(host.actor, access.workflow_only), true)!
		}
		view := current.view(host.actor, Graph{})!
		return str_field(vroom.packet_with_attachments(view, room, 32768, files)!.as_map(), 'digest')
	}
	return durable.AutoSummary{
		allowed:        worker.allow_auto_compact
		pin:            h.broker.pin
		context_window: worker.context_window
		policy:         policy
		retry:          worker.retry
		guard:          guard
		packet:         packet
		reads:          fn [h, host] (room map[string]json2.Any, task map[string]json2.Any) !durable.ReadProjection {
			return h.project_reads(host, room, task)!
		}
		invoke:         h.summary_invocation(host, choice)
	}
}
