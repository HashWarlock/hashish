module extensions

import hashish.internal.contracts
import hashish.internal.model { BudgetLayer, ContextBudget, field, plan_id, resolve_budget }
import hashish.internal.schema
import json2

const invalid_budget = 'Invalid model compaction budget or context window'

// Approved settings are bounded at review time, including combinations
// that are unreachable in the room currently open on this device.
fn token_override(raw map[string]json2.Any, key string) !i64 {
	n, sign := schema.schema_integer(field(raw, key))
	if sign != 0 || n < 0 || n > 9999999 || (key != 'backgroundTokens' && n == 0)
		|| (key == 'keepRecentTokens' && n > 20000) { return error(invalid_budget + ' (token)') }
	return n
}

fn budget_layer(data json2.Any, nested bool, root bool) !BudgetLayer {
	if data !is map[string]json2.Any || data.as_map().len == 0 { return error(invalid_budget + ' (empty layer)') }
	raw := data.as_map()
	for key, value in raw {
		match key {
			'enabled' { if value !is bool { return error(invalid_budget + ' (enabled)') } }
			'reserveTokens', 'keepRecentTokens', 'backgroundTokens' {}
			'modelOverrides' { if !nested { return error(invalid_budget + ' (nested model)') } }
			'profiles' { if !root { return error(invalid_budget + ' (nested profile)') } }
			else { return error(invalid_budget + ' (unexpected key)') }
		}
	}
	return BudgetLayer{
		enabled: if 'enabled' in raw { ?bool(field(raw, 'enabled').bool()) } else { none }
		reserve: if 'reserveTokens' in raw { ?i64(token_override(raw, 'reserveTokens')!) } else { none }
		keep: if 'keepRecentTokens' in raw { ?i64(token_override(raw, 'keepRecentTokens')!) } else { none }
		background: if 'backgroundTokens' in raw { ?i64(token_override(raw, 'backgroundTokens')!) } else { none }
	}
}

fn budget_overrides(raw map[string]json2.Any, ids []string) !map[string]BudgetLayer {
	mut models := map[string]BudgetLayer{}
	if 'modelOverrides' !in raw { return models }
	overrides := field(raw, 'modelOverrides')
	if overrides !is map[string]json2.Any || overrides.as_map().len !in 1 .. 33 { return error(invalid_budget + ' (model count)') }
	for id, settings in overrides.as_map() {
		if id !in ids { return error('Compaction override requires an approved model ID') }
		models[id] = budget_layer(settings, false, false)!
	}
	return models
}

fn checked_budget(window int, base BudgetLayer, room BudgetLayer, worker_model BudgetLayer,
	room_model BudgetLayer) !ContextBudget {
	budget := resolve_budget(base, room, worker_model, room_model)!
	if !contracts.summary_budget(window, budget.reserve, budget.keep, budget.background) {
		return error(invalid_budget + ' (combined policy)')
	}
	return budget
}

// The worker already binds the provider. Keys are exact model IDs,
// including slashes. The empty choice belongs only to a legacy worker.
fn approved_compaction(value json2.Any, window int, ids []string) !(CompactionBudget, map[string]map[string]ContextBudget) {
	base := budget_layer(value, true, true)!
	if base.reserve == none || base.keep == none || base.background == none { return error(invalid_budget + ' (missing required)') }
	empty := BudgetLayer{}
	defaults := checked_budget(window, base, empty, empty, empty)!
	basic := CompactionBudget{defaults.reserve, defaults.keep, defaults.background}
	mut book := map[string]map[string]ContextBudget{}
	raw := value.as_map()
	if raw.len == 3 { return basic, book }
	worker_models := budget_overrides(raw, ids)!
	mut profiles := map[string]json2.Any{}
	if 'profiles' in raw {
		options := field(raw, 'profiles')
		if options !is map[string]json2.Any || options.as_map().len !in 1 .. 17 { return error(invalid_budget + ' (profile count)') }
		for name, settings in options.as_map() {
			if !plan_id(name) { return error('Invalid compaction profile name') }
			profiles[name] = settings
		}
	}
	profiles[''] = json2.Any(map[string]json2.Any{})
	for name, settings in profiles {
		room := if name == '' { empty } else { budget_layer(settings, true, false)! }
		room_models := budget_overrides(settings.as_map(), ids)!
		mut budgets := map[string]ContextBudget{}
		choices := if ids.len == 0 { [''] } else { ids.clone() }
		for id in choices {
			budgets[id] = checked_budget(window, base, room, worker_models[id], room_models[id])!
		}
		book[name] = budgets
	}
	return basic, book
}

pub fn (worker Manifest) budget(profile string, id string) !ContextBudget {
	if !worker.allows_model(id) || worker.compaction.reserve == 0 { return error(invalid_budget + ' (model grant)') }
	if worker.budgets.len == 0 && profile == '' {
		return ContextBudget{true, worker.compaction.reserve, worker.compaction.keep, worker.compaction.background}
	}
	if profile !in worker.budgets { return error('Compaction profile unavailable') }
	return worker.budgets[profile][id] or { return error(invalid_budget + ' (model lookup)') }
}
