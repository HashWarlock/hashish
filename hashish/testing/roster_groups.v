module testing

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

fn synced_manager(origin json2.Any) string {
	by := origin.as_map()
	name := str_field(by, 'name')
	if str_field(by, 'kind') == 'plugin' && str_field(by, 'plugin') == 'pi.things'
		&& name.starts_with(group_roster_prefix) {
		return name
	}
	return ''
}

// On a fresh binding no roster membership is verified. Preserve all
// groups, saved grants and memberships supplied by other sources.
fn (mut v PeopleView) suspend_roster(scope string) ! {
	for key in v.docs.keys() {
		if !key.starts_with('member/') { continue }
		source := synced_manager(field(v.row(key)!, 'source'))
		if contracts.plugin_roster_suspend(source != '', scope != '' && scope != source) {
			v.docs.delete(key)
		}
	}
}

fn (mut v PeopleView) reconcile_groups(source RosterScope, groups []RosterGroup) ! {
	scope := source.key()!
	manager := roster_source(scope)
	if groups.len > 256 { return error(unavailable) }
	mut wanted := map[string]bool{}
	mut desired := map[string]bool{}
	mut additions := 0
	for item in groups {
		id := source.group_id(item.subject)!
		if !directory_name(item.name) || item.members.len > 256 || id in wanted {
			return error(unavailable)
		}
		wanted[id] = true
		v.docs['group/' + id] = json2.Any({
			'group':     json2.Any(id)
			'name':      item.name
			'managedBy': manager
		})
		for subject in item.members {
			if !thing_text(subject) { return error(unavailable) }
			enrollment := v.docs[enrollment_key(source, subject)!] or { continue }
			person := str_field(enrollment.as_map(), 'person')
			key := member_key(id, person, thing_key(manager, false)!)
			if key in desired { continue }
			desired[key] = true
			additions++
			if additions > 256 { return error(unavailable) }
			v.put_member(id, person, thing_key(manager, false)!, manager)
		}
	}
	for key in v.docs.keys() {
		if !key.starts_with('member/') || key in desired { continue }
		if field(v.row(key)!, 'source') == manager { v.docs.delete(key) }
	}
	for key in v.docs.keys() {
		if !key.starts_with('group/') || key.all_after('/') in wanted { continue }
		if field(v.row(key)!, 'managedBy') == manager { v.delete_group(key.all_after('/'))! }
	}
}

fn (v &PeopleView) roster_allows(party string, name string, role string) !bool {
	if !party.starts_with('group/') { return true }
	scope := synced_manager(field(v.row(party)!, 'managedBy'))
	old := v.docs[name] or { json2.Any(map[string]json2.Any{}) }
	prior := str_field(old.as_map(), 'role') in directory_rungs
	source := v.sources[scope] or { RosterRegistration{} }
	return contracts.plugin_roster_grant(scope != '', source.verified, role == 'none', prior)
}
