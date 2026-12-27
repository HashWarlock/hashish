module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.extensions
import hashish.internal.model { sorted_keys, str_field }
import json2

fn (h Harness) require_budget_edit(actor string, skills map[string]string, choice TurnChoice,
	profile string) ! {
	approved := choice.provider != '' && h.approved_model(actor, choice)
	offered := approved && profile != '' && profile in h.broker.skills[choice.provider].worker.budgets
	if 'vroom.context' !in skills || !contracts.budget_edit('vroom.read' in skills, 'vroom.write' in skills,
		'vroom.generate' in skills, 'vroom.run' in skills, profile == '' && choice.provider == '',
		approved, offered) {
		return error('Compaction profile denied')
	}
}

fn (h Harness) save_compaction(host Host, args map[string]json2.Any, skills map[string]string) !json2.Any {
	choice := turn_choice(args)
	profile := str_field(args, 'profile')
	h.require_budget_edit(host.actor, skills, choice, profile)!
	return durable.set_compaction(h.root, h.broker.product_id, host.actor + '@' + host.user, args,
		fn [h, host, choice, profile] () ! {
			current := h.summary_authority(host, true)!
			access := current.grants(host.user, host.actor)!
			current.require_budget_edit(host.actor, current.map_skills(host.actor, access.workflow_only),
				choice, profile)!
		})!
}

// Read the choice at the input revision. Never take settings from a
// later edit or a client-provided budget. A removed reference fails closed.
fn (h Harness) room_budget(worker extensions.Manifest, choice TurnChoice, id string,
	revision int) !(durable.CompactionPolicy, string) {
	saved := durable.compaction_profile(h.root, h.broker.product_id, id, revision)!
	selection := contracts.budget_selection(saved.profile != '', choice.provider == saved.provider,
		saved.profile in worker.budgets)
	if selection < 0 { return error('Saved compaction profile unavailable') }
	profile := if selection == 1 { saved.profile } else { '' }
	if worker.compaction.reserve == 0 { return durable.CompactionPolicy{enabled: false}, '' }
	budget := worker.budget(profile, choice.model_id)!
	return durable.CompactionPolicy{budget.enabled, budget.reserve, budget.keep, budget.background}, profile
}

fn budget_offers(worker extensions.Manifest) []json2.Any {
	mut offers := []json2.Any{}
	for profile in sorted_keys(worker.budgets.keys()) {
		for id in sorted_keys(worker.budgets[profile].keys()) {
			policy := worker.budgets[profile][id]
			offers << json2.Any({
				'profile': json2.Any(profile)
				'modelId': id
				'enabled': policy.enabled
				'reserveTokens': policy.reserve
				'keepRecentTokens': policy.keep
				'backgroundTokens': policy.background
			})
		}
	}
	return offers
}
