module engine

import hashish.internal.contracts
import hashish.internal.model { field, sorted_keys, str_field, valid_model_id, valid_thinking_level }
import json2

// A key is a reference into the product owner's policy, never an
// executable or a host address. Resolve it before checking actor grants.
fn configured_model(defaults map[string]json2.Any) TurnChoice {
	row := field(defaults, 'model').as_map()
	named := field(row, 'provider')
	provider := if named is string {
		named.str()
	} else {
		keys := field(defaults, 'providerKeys').as_map()
		str_field(keys, str_field(named.as_map(), 'thing'))
	}
	id := str_field(row, 'model')
	level := if 'thinking' in row { str_field(row, 'thinking') } else { 'medium' }
	if !contracts.model_setting_valid(provider.len, id.len, valid_thinking_level(level), valid_model_id(id)) {
		return TurnChoice{}
	}
	return TurnChoice{ provider: provider, model_id: id, thinking: level }
}

// Pi offers the first model of the last non-empty row. Vroom's provider
// menu has stable skill order. Legacy workers without IDs have no model
// rows and keep the existing single-choice fallback in the session UI.
fn (h Harness) initial_choice(actor string, defaults map[string]json2.Any) TurnChoice {
	configured := field(defaults, 'model') is map[string]json2.Any
	want := configured_model(defaults)
	mut names := sorted_keys(h.broker.skills.keys())
	names.reverse_in_place()
	for name in names {
		if configured && name != want.provider { continue }
		worker := h.broker.skills[name].worker
		if !contracts.model_candidate(h.model_allowed(actor, name), worker.model_ids.len,
			configured, name == want.provider, want.model_id in worker.model_ids) {
			continue
		}
		id := if configured { want.model_id } else { worker.model_ids[0] }
		asked := if configured { want.thinking } else { 'medium' }
		level := if worker.thinking_levels.len > 0 { asked } else { '' }
		choice := TurnChoice{
			provider:     name
			model_id:     id
			thinking:     level
			run_thinking: effective_thinking(level, thinking_mask(worker.thinking_levels[id]))
		}
		if offered_choice(worker, choice) { return choice }
	}
	return TurnChoice{}
}

fn (choice TurnChoice) suggestion() json2.Any {
	mut row := {
		'provider': json2.Any(choice.provider)
		'modelId':  choice.model_id
	}
	if choice.thinking != '' {
		row['thinkingLevel'] = choice.thinking
		row['runThinkingLevel'] = choice.run_thinking
	}
	return json2.Any(row)
}

// Suggestions are scoped to this reader. They are never persisted,
// inherited by a fork, or authority to queue a generation.
fn (h Harness) review_models(actor string, allowed bool, current bool, saved TurnChoice, mut result map[string]json2.Any) {
	defaults := field(h.registry, 'sessionDefaults').as_map()
	configured := field(defaults, 'model') is map[string]json2.Any
	stored := saved.provider != ''
	candidate := if current && allowed && !stored {
		h.initial_choice(actor, defaults)
	} else {
		TurnChoice{}
	}
	offered := candidate.provider != ''
	source := contracts.model_initial(allowed && current, stored, allowed && stored && h.approved_model(actor, saved),
		configured, offered, offered)
	if source in [0, 4] {
		for key in ['defaultProvider', 'defaultModelId', 'defaultThinkingLevel',
			'defaultRunThinkingLevel'] {
			result.delete(key)
		}
		if source == 4 { result['providerUnavailable'] = true }
	} else if source in [2, 3] {
		result['suggestedModel'] = candidate.suggestion()
		result['suggestionSource'] = if source == 2 { 'policy' } else { 'catalog' }
	}
	mut caches := map[string]json2.Any{}
	for name in sorted_keys(h.broker.skills.keys()) {
		worker := h.broker.skills[name].worker
		if !worker.prompt_cache.enabled { continue }
		if contracts.model_cache_visible(allowed, worker.prompt_cache.enabled, h.model_allowed(actor, name), current) {
			caches[name] = worker.cache_offer()
		}
	}
	if caches.len > 0 { result['promptCaches'] = json2.Any(caches) }
}
