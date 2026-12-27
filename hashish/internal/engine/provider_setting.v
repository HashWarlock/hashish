module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, str_field, valid_model_id }
import json2

// A setting changes the initial selection in Ask model. Generation still
// requires the client to name a worker and submit the reviewed revision.
fn (h Harness) require_provider_setting(actor string, skills map[string]string, choice TurnChoice) ! {
	if !contracts.provider_setting('vroom.read' in skills, 'vroom.write' in skills,
		'vroom.generate' in skills, 'vroom.run' in skills, choice.provider == '',
		choice.provider != '' && h.approved_model(actor, choice)) {
		return error('Model provider setting denied')
	}
}

fn (h Harness) save_room_provider(host Host, args map[string]json2.Any, skills map[string]string) !json2.Any {
	if field(args, 'provider') !is string { return error('Expected a model provider or an empty string') }
	provider := str_field(args, 'provider')
	model_id := str_field(args, 'modelId')
	if 'modelId' in args && (provider == '' || !valid_model_id(model_id)) {
		return error('Invalid Vroom model selection')
	}
	choice := turn_choice(args)
	h.require_provider_setting(host.actor, skills, choice)!
	return durable.set_provider(h.root, h.broker.product_id, host.actor + '@' + host.user, args, fn [h, host, choice] () ! {
		if host.identify()!.principal()! != host.user { return error('Vroom account changed') }
		current := host.open(h.root, false)!
		access := current.grants(host.user, host.actor)!
		if current.broker.product_id != h.broker.product_id || current.broker.pin != h.broker.pin {
			return error('Model provider policy changed')
		}
		current.require_provider_setting(host.actor, current.map_skills(host.actor, access.workflow_only),
			choice)!
	})!
}

// Room settings are shared. Never disclose a saved alias to a viewer
// who cannot select it, or silently replace it with another provider.
fn (h Harness) room_with_provider(host Host, id string, setting_only bool) !json2.Any {
	room := if setting_only {
		durable.provider_setting(h.root, h.broker.product_id, id)!
	} else {
		durable.read_with_provider(h.root, h.broker.product_id, id)!
	}
	provider := str_field(room.as_map(), 'defaultProvider')
	budget_provider := str_field(room.as_map(), 'compactionProvider')
	if provider == '' && budget_provider == '' && !setting_only { return room }
	if host.identify()!.principal()! != host.user { return error('Vroom account changed') }
	current := host.open(h.root, false)!
	access := current.grants(host.user, host.actor)!
	skills := current.map_skills(host.actor, access.workflow_only)
	if current.broker.product_id != h.broker.product_id || current.broker.pin != h.broker.pin
		|| 'vroom.read' !in skills { return error('Vroom read access changed') }
	if setting_only && 'vroom.generate' !in skills { return error('Model provider access changed') }
	choice := TurnChoice{
		provider:     provider
		model_id:     str_field(room.as_map(), 'defaultModelId')
		thinking:     str_field(room.as_map(), 'defaultThinkingLevel')
		run_thinking: str_field(room.as_map(), 'defaultRunThinkingLevel')
	}
	mut result := room.as_map().clone()
	if budget_provider != '' && (!can_draft(skills) || !current.model_allowed(host.actor, budget_provider)
		|| str_field(result, 'compactionProfile') !in current.broker.skills[budget_provider].worker.budgets) {
		result.delete('compactionProvider')
		result.delete('compactionProfile')
		if can_draft(skills) { result['compactionUnavailable'] = true }
	}
	if provider != '' && ('vroom.generate' !in skills || !current.approved_model(host.actor, choice)) {
		result.delete('defaultProvider')
		result.delete('defaultModelId')
		result.delete('defaultThinkingLevel')
		result.delete('defaultRunThinkingLevel')
		if 'vroom.generate' in skills { result['providerUnavailable'] = true }
	}
	return result
}
