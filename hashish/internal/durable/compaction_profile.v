module durable

import hashish.internal.chord
import hashish.internal.model { field, plan_id, str_field }
import json2

const profile_key = 'compaction-profile'

// Only a provider alias and the name of a reviewed profile are durable.
// The current registry still decides which numeric values can be used.
pub struct ProfileSelection {
pub:
	provider string
	profile  string
}

fn profile_selection(snapshot chord.Snapshot) !ProfileSelection {
	if profile_key !in snapshot.docs { return ProfileSelection{} }
	value := field(snapshot.docs, profile_key)
	if value is map[string]json2.Any && value.as_map().len == 2 {
		provider := str_field(value, 'provider')
		profile := str_field(value, 'profile')
		if valid_name(provider) && plan_id(profile) { return ProfileSelection{provider, profile} }
	}
	return error('Invalid stored compaction profile')
}

pub fn compaction_profile(root string, product string, id string, revision int) !ProfileSelection {
	validate_scope(product)!
	validate_id(id)!
	if revision < 1 { return error('Invalid profile revision') }
	snapshot := chord.select_at(root, product, id, revision, ['summary', profile_key])!
	checked_summary(snapshot, product)!
	return profile_selection(snapshot)!
}

pub fn set_compaction(root string, product string, actor string, args map[string]json2.Any,
	guard fn () !) !json2.Any {
	return write_attempt(root, product, actor, args, 'set_compaction', 0, guard)!
}
