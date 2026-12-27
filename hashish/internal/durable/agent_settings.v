module durable

// Pi's agent document contains data only. Registered tools and callbacks
// are resolved afresh by the authorized host, never by a persisted path.
import hashish.internal.contracts
import hashish.internal.model { encode, field, loaded_tool_names, str_field, strings_any, valid_model_id, valid_thinking_level }
import hashish.internal.security { outcome_matches }
import json2

const agent_invalid = 'Conversation unavailable'
const agent_keys = ['model', 'thinkingLevel', 'extensions', 'tools', 'modelTools', 'instructions',
	'cwd', 'maxTurns', 'compaction']

fn agent_object(value json2.Any) !map[string]json2.Any {
	if value !is map[string]json2.Any { return error(agent_invalid) }
	mut budget := JsonlBudget{ bytes: 16384, values: 2048 }
	if !budget.accepts(value, 0) || encode(value).len > 16384
		|| !outcome_matches('noCredentials', json2.Any(json2.null), value) {
		return error(agent_invalid)
	}
	return value.as_map()
}

fn agent_names(raw json2.Any) ![]string {
	if raw !is []json2.Any || raw.as_array().len > 128 { return error(agent_invalid) }
	mut names := []string{}
	for item in raw.as_array() {
		if item !is string || !task_label(item.str()) { return error(agent_invalid) }
		names << item.str()
	}
	return names
}

fn agent_filter(key string, raw json2.Any) ! {
	if raw is []json2.Any {
		agent_names(raw)!
		return
	}
	fields := agent_object(raw)!
	if key == 'tools' && 'remove' !in fields { return error(agent_invalid) }
	for action, list in fields {
		if action != 'remove' && (key == 'tools' || action != 'add') { return error(agent_invalid) }
		agent_names(list)!
	}
}

fn agent_budget(raw json2.Any, overrides bool) ! {
	for key, item in agent_object(raw)! {
		match key {
			'enabled' {
				if item !is bool { return error(agent_invalid) }
			}
			'reserveTokens', 'keepRecentTokens', 'backgroundTokens' {
				if !contracts.agent_count(query_id(raw.as_map(), key)!, false) {
					return error(agent_invalid)
				}
			}
			'modelOverrides' {
				if !overrides { return error(agent_invalid) }
				models := agent_object(item)!
				if models.len > 64 { return error(agent_invalid) }
				for name, policy in models {
					provider, model_id := name.split_once('/') or { return error(agent_invalid) }
					if !task_label(provider) || !valid_model_id(model_id) {
						return error(agent_invalid)
					}
					agent_budget(policy, false)!
				}
			}
			else { return error(agent_invalid) }
		}
	}
}

fn agent_setting(key string, value json2.Any) bool {
	match key {
		'model' {
			if value !is map[string]json2.Any { return false }
			return value.len == 2 && task_label(str_field(value, 'provider'))
				&& valid_model_id(str_field(value, 'modelId'))
		}
		'thinkingLevel' { return value is string && valid_thinking_level(value.str()) }
		'extensions', 'tools', 'modelTools' { agent_filter(key, value) or { return false } }
		'instructions', 'cwd' {
			return value is string && safe_text(value.str(), if key == 'cwd' { 1024 } else { 4096 }, key != 'cwd')
		}
		'maxTurns' {
			n := query_id({
				'n': value
			}, 'n') or { return false }
			return contracts.agent_count(n, true)
		}
		'compaction' { agent_budget(value, true) or { return false } }
		else { return false }
	}
	return true
}

fn agent_change(previous json2.Any, change json2.Any) !json2.Any {
	patch := agent_object(change)!
	query_keys(patch, agent_keys)!
	mut draft := previous.as_map().clone()
	for key in agent_keys {
		value := field(patch, key)
		match contracts.agent_field(key in patch, value is json2.Null, agent_setting(key, value)) {
			1 { continue }
			2 { draft.delete(key) }
			3 { draft[key] = tail_snapshot(value) }
			else { return error(agent_invalid) }
		}
	}
	agent_object(draft)!
	return draft
}

fn agent_list(row map[string]json2.Any, key string) []string {
	items := field(row, key)
	if items is []json2.Any { return items.map(it.str()) }
	return []string{}
}

// Pi addTools edits both stored filters by name. A missing registration
// stays dormant until an authorized host can resolve that name again.
fn agent_load_tools(state json2.Any, names []string) !json2.Any {
	agent_names(strings_any(names))!
	mut patch := map[string]json2.Any{}
	for key in ['tools', 'modelTools'] {
		value := field(state.as_map(), key)
		if value is []json2.Any {
			patch[key] = strings_any(loaded_tool_names(value.map(it.str()), names))
			continue
		}
		edit := value.as_map()
		remove := agent_list(edit, 'remove').filter(it !in names)
		mut changed := map[string]json2.Any{}
		if key == 'modelTools' {
			changed['add'] = strings_any(loaded_tool_names(agent_list(edit, 'add'), names))
		} else if remove.len == agent_list(edit, 'remove').len {
			continue
		}
		if remove.len > 0 || key == 'tools' { changed['remove'] = strings_any(remove) }
		patch[key] = changed
	}
	return agent_change(state, patch)!
}
