module roomplugins

import hashish.internal.model
import json2

// A profile holds only typed preferences and identifiers. An observed
// conversation is a different input shape and has no settings fields.
fn profile_label(id string) bool {
	return id.len in 1 .. 129 && id.bytes().all(it.is_alnum() || it in [45, 46, 58, 95])
}

fn profile_keys(value json2.Any, required []string, optional []string) bool {
	if value !is map[string]json2.Any { return false }
	keys := value.as_map().keys()
	return required.all(it in keys) && keys.all(it in required || it in optional)
}

fn profile_string(value json2.Any, allow_empty bool) bool {
	return value is string && (allow_empty || value.len > 0) && value.runes().len <= 200
		&& (value == '' || source_safe_text(value))
}

fn profile_location(value json2.Any) bool {
	return value is json2.Null || (profile_keys(value, ['machine', 'folder'], [])
		&& profile_label(source_text(value, 'machine')) && session_folder_valid(source_text(value, 'folder')))
}

fn profile_model(value json2.Any) bool {
	return value is json2.Null || (profile_keys(value, ['provider', 'model', 'thinking'], [])
		&& profile_label(source_text(value, 'provider'))
		&& source_safe_text(source_text(value, 'model')) && model.valid_thinking_level(source_text(value, 'thinking')))
}

fn profile_tools(value json2.Any) bool {
	if value is json2.Null { return true }
	if value !is []json2.Any || value.as_array().len > 512 { return false }
	mut seen := map[string]bool{}
	for item in value.as_array() {
		if item !is string || !failure_label(item) || item.str() in seen { return false }
		seen[item.str()] = true
	}
	return true
}

fn profile_policy(value json2.Any) bool {
	if value !is map[string]json2.Any { return false }
	for k, entry in value.as_map() {
		if k == 'enabled' && entry is bool { continue }
		if k !in ['reserveTokens', 'keepRecentTokens', 'backgroundTokens'] || !source_uint(entry) {
			return false
		}
	}
	return true
}

fn profile_compaction(value json2.Any) bool {
	if value is json2.Null { return true }
	if value !is map[string]json2.Any { return false }
	mut policy := value.as_map().clone()
	if overrides := policy['modelOverrides'] {
		if overrides !is map[string]json2.Any || overrides.as_map().len > 256 { return false }
		for key, entry in overrides.as_map() {
			if !source_safe_text(key) || !key.contains('/') || !profile_policy(entry) {
				return false
			}
		}
		policy.delete('modelOverrides')
	}
	return profile_policy(policy)
}

fn profile_settings(value json2.Any) bool {
	if !profile_keys(value, ['conversation'], ['model', 'location', 'name', 'forkedAt', 'tools',
		'compaction', 'reply'])
		|| !profile_label(source_text(value, 'conversation')) || value.as_map().len < 2 {
		return false
	}
	for key, v in value.as_map() {
		valid := match key {
			'model' { profile_model(v) }
			'location' { profile_location(v) }
			'name' { profile_string(v, false) && v.str() != 'main' }
			'tools' { profile_tools(v) }
			'compaction' { profile_compaction(v) }
			'forkedAt' { 'name' in value.as_map() && source_uint(v) && v.i64() > 0 }
			'reply' { 'name' in value.as_map() && v is map[string]json2.Any }
			else { key == 'conversation' }
		}
		if !valid { return false }
	}
	return true
}

fn profile_run(value json2.Any) bool {
	match source_kind(value) {
		'idle' { return profile_keys(value, ['kind'], []) }
		'stopped' {
			return profile_keys(value, ['kind'], ['reason']) && ('reason' !in value.as_map()
				|| profile_string(source_value(value, 'reason'), true))
		}
		'failed' {
			return profile_keys(value, ['kind', 'reason'], ['detail'])
				&& profile_string(source_value(value, 'reason'), true)
				&& ('detail' !in value.as_map() || source_value(value, 'detail') is string)
		}
		'busy' {
			if !profile_keys(value, ['kind'], ['work']) { return false }
			if 'work' !in value.as_map() { return true }
			work := source_value(value, 'work')
			if !profile_keys(work, ['startedAt', 'rounds', 'step'], []) || !source_uint(source_value(work, 'startedAt'))
				|| !source_uint(source_value(work, 'rounds')) {
				return false
			}
			step := source_value(work, 'step')
			if source_kind(step) == 'tools' {
				return profile_keys(step, ['kind', 'names'], []) && source_value(step, 'names') is []json2.Any
					&& profile_tools(source_value(step, 'names'))
			}
			return profile_keys(step, ['kind'], []) && source_kind(step) in ['thinking', 'compacting',
				'working']
		}
		else { return false }
	}
}

fn profile_observation(value json2.Any) bool {
	return profile_keys(value, ['conversation', 'name', 'model', 'location', 'run', 'lastActivityAt'], [])
		&& profile_label(source_text(value, 'conversation')) && profile_string(source_value(value, 'name'), true)
		&& profile_model(source_value(value, 'model')) && profile_location(source_value(value, 'location'))
		&& profile_run(source_value(value, 'run')) && source_uint(source_value(value, 'lastActivityAt'))
}
