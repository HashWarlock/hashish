module testing

import context
import hashish.internal.contracts
import hashish.internal.model { render }

// Values are JSON, including the quotes around a string. A frozen
// field has no bound value and only permits an unchanged write.
pub struct PolicyChange {
pub:
	field string
	from  string
	to    string
}

fn (entry PolicyLock) check_change(seed string, change PolicyChange) ! {
	if !label(change.field) || change.from.len > 65536 || change.to.len > 65536 {
		return error('invalid/policyChange')
	}
	from := render(thing_json(change.from)!, .canonical)
	to := render(thing_json(change.to)!, .canonical)
	bound := entry.fields[change.field]
	if !contracts.policy_field_write(entry.active(), seed != '' && entry.seed == seed,
		change.field in entry.fields, from == to, bound != '', bound == to) {
		return error('forbidden/policyLocked')
	}
}

// Read the policy at the time of the check. An earlier PolicyNow
// snapshot is useful for display only. The directory's own commits
// use the same check under their writer lease.
pub fn (r PolicySnapshots) check_locks(kind string, seed string, changes []PolicyChange, ctx context.Context) ! {
	if !make_kind_name(kind) || (seed != '' && !item_id(seed)) || changes.len > 64 {
		return error('invalid/policyChange')
	}
	now := r.read(ctx)!
	if !now.installed { return error('unavailable/policyUnavailable') }
	entry := now.gates[kind] or { now.locked[kind] }
	for change in changes {
		if thing_cancelled(ctx) { return error(unavailable) }
		entry.check_change(seed, change)!
	}
	if thing_cancelled(ctx) { return error(unavailable) }
}

// Effects are closed before installation, while the kind is absent
// and during both the applying and held-closed phases.
pub fn (now PolicyNow) effects_open(kind string) bool {
	return contracts.policy_effects_open(now.installed, kind in now.registered, kind in now.gates)
}

fn (d &PeopleDirectory) policy_kinds() map[string]bool {
	catalog := d.available_makers()
	mut kinds := map[string]bool{}
	mut names := make_options.clone()
	names << 'test.guard'
	if d.config.making_rules { names << making_items }
	if d.config.radius { names << radius_account }
	names << catalog.kinds.keys()
	for name in names {
		if !workspace_maker(name) && d.registration(name, catalog) != '' { kinds[name] = true }
	}
	return kinds
}
