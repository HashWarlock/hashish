module testing

import context
import hashish.internal.contracts
import hashish.internal.model { registry_entries, sorted_keys, str_field }
import json2

const policy_keeps_key = 'policyKeeps'

pub struct PolicySwitch {
pub:
	kind  string
	field string
}

// The target is a keyed thing. Only the derived identity and the switch
// survive installation. A move or recreation does not change that identity.
pub struct PolicyKeep {
pub:
	kind    string
	key     string
	control PolicySwitch
}

fn policy_switch(row map[string]json2.Any) PolicySwitch {
	return PolicySwitch{str_field(row, 'kind'), str_field(row, 'field')}
}

fn (control PolicySwitch) valid() bool {
	return make_kind_name(control.kind) && !workspace_maker(control.kind) && label(control.field)
}

fn validate_policy_keeps(entries map[string]json2.Any) ! {
	if entries.len !in 1 .. 513 { return error('invalid/policyKeep') }
	for id, raw in entries {
		if !derived_thing(id) || raw !is map[string]json2.Any { return error('invalid/policyKeep') }
		row := raw.as_map()
		if row.len != 2 || !policy_switch(row).valid() {
			return error('invalid/policyKeep')
		}
	}
}

// Trusted plugin installation only. Resolve and replace the entire set
// under the same directory lease used for deletion. Last declaration wins.
pub fn (t TestThings) install_policy_keeps(keeps []PolicyKeep, ctx context.Context) ! {
	if keeps.len > 512 { return error('invalid/policyKeep') }
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || d.settings.request_restore != '' { return error(unavailable) }
	mut v := d.question_snapshot()!
	if v.before.revision != d.settings.head { return error(unavailable) }
	mut next := map[string]json2.Any{}
	for keep in keeps {
		if keep.key.len > 65536 || workspace_maker(keep.kind) || !keep.control.valid() {
			return error('invalid/policyKeep')
		}
		id := thing_id_for(v.root_uuid(), keep.kind, keep.key) or { return error('invalid/policyKeep') }
		if v.config.radius && radius_targets.any(v.radius_id(it) == id) {
			return error('invalid/policyKeep')
		}
		next[id] = json2.Any({
			'kind':  json2.Any(keep.control.kind)
			'field': keep.control.field
		})
	}
	if registry_entries(v.before.docs, policy_keeps_key) == next { return }
	if next.len == 0 {
		v.docs.delete(policy_keeps_key)
	} else {
		v.docs[policy_keeps_key] = json2.Any(next)
	}
	v.advance_policy()!
	v.validate()!
	d.publish(v, ctx)!
}

fn (v &PeopleView) policy_keeps() map[string]PolicySwitch {
	mut result := map[string]PolicySwitch{}
	for id, raw in registry_entries(v.docs, policy_keeps_key) {
		result[id] = policy_switch(raw.as_map())
	}
	if v.config.radius {
		for target in radius_targets {
			id := v.radius_id(target)
			result[id] = target.control
		}
	}
	return result
}

fn (p PolicyLock) protects_field(name string) bool {
	value := p.fields[name]
	return contracts.policy_protects(p.active(), name in p.fields, value == '', value == 'true')
}

// A pending gate takes precedence over the last settled value.
pub fn (now PolicyNow) protects(thing string) ?PolicySwitch {
	control := now.keeps[thing] or { return none }
	entry := now.gates[control.kind] or { now.locked[control.kind] or { return none } }
	if !entry.protects_field(control.field) { return none }
	return control
}

pub fn (now PolicyNow) kept_by(thing string) string {
	control := now.protects(thing) or { return '' }
	entry := now.gates[control.kind] or { now.locked[control.kind] }
	return entry.by
}

fn (v &PeopleView) protects_thing(id string) bool {
	if v.config.radius {
		for target in radius_targets {
			if id == v.radius_id(target) {
				return v.locks[radius_account].protects_field(target.control.field)
			}
		}
	}
	raw := registry_entries(v.docs, policy_keeps_key)[id] or { return false }
	control := policy_switch(raw.as_map())
	entry := v.locks[control.kind] or { return false }
	return entry.protects_field(control.field)
}

// Direct delete, including a server call. Structural checks come first.
fn (v &PeopleView) check_removal(id string) ! {
	if 'fixed' in v.row('thing/' + id)! { return error('invalid/fixedStays') }
	if contracts.policy_keep_refusal(v.protects_thing(id), true, false, false, false) == 1 {
		return error('forbidden/policyKept')
	}
}

// Walk the persisted homes, including archived descendants. A staged
// operation gets a fresh view under the writer lease at commit.
fn (v &PeopleView) check_kept_inside(q WorkspaceIntent) ! {
	cutting := q.method == 'removeWorkspace' || (q.method == 'archiveWorkspace' && q.archive)
	if !cutting || (!v.config.radius && policy_keeps_key !in v.docs) { return }
	entries := v.policy_keeps()
	for id in sorted_keys(entries.keys()) {
		control := entries[id]
		if !v.locks[control.kind].protects_field(control.field) { continue }
		home := v.item_home(id)
		inside := home != '' && v.below(home, q.item)
		if contracts.policy_keep_refusal(true, false, q.actor.kind != 'server', cutting, inside) == 2 {
			return error('forbidden/policyKeptInside')
		}
	}
}
