module testing

import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.nativeicu
import hashish.internal.roomroles
import json2

// Kept only until publication. Never serialize an actor into the directory.
struct GroupIntent {
	actor  Actor
	action int
	group  string
	person string
	at     string
}

fn group_intent(method string, args map[string]json2.Any, actor Actor) !GroupIntent {
	action := match method {
		'addMember' { 1 }
		'removeMember' { 2 }
		'renameGroup' { 3 }
		'removeGroup' { 4 }
		else { return error(unavailable) }
	}
	group := str_field(args, 'group')
	person := str_field(args, 'person')
	at := str_field(args, 'workspace')
	if args.len != 2 || !known_group_id(group) || (action <= 2 && !directory_id(person))
		|| (action == 3 && !directory_name(str_field(args, 'name')))
		|| (action == 4 && !label(at)) {
		return error(unavailable)
	}
	return GroupIntent{actor, action, group, person, at}
}

fn (v &PeopleView) allowed(check GroupIntent) !bool {
	who := check.actor
	manager := v.access(who, check.group)! == 'change'
	if !manager { return false }
	mut offered := false
	mut share := false
	if check.action == 1 {
		owner := v.owner_flag(who.id)
		target := 'person/' + check.person
		exists := target in v.docs
		together := exists && !owner && v.meets(v.projection(who)!, target)!
		offered = contracts.group_offered(exists, owner, together)
	} else if check.action == 4 {
		share = v.workspace_admin(v.projection(who)!, check.at)!
	}
	return contracts.group_edit(check.action, who.kind == 'person' && who.sign_in != '',
		manager, offered, share)
}

fn (mut v PeopleView) delete_group(group string) ! {
	target := 'group/' + group
	if target !in v.docs { return error(unavailable) }
	for key in v.docs.keys() {
		if key.starts_with('invite/') && str_field(v.row(key)!, 'group') == group {
			v.docs.delete(key)
			continue
		}
		kind := match key.all_before('/') {
			'group' { 1 }
			'member' { 2 }
			'role' { 3 }
			'elevation' { 4 }
			else { continue }
		}
		row := v.row(key)!
		matches := if kind <= 2 {
			str_field(row, 'group') == group
		} else {
			thing_key(field(row, 'party'), true)! == target
		}
		if contracts.group_purge(kind, matches) { v.docs.delete(key) }
	}
}

fn (v &PeopleView) group_read(actor Actor, method string, args map[string]json2.Any) !string {
	id := str_field(args, 'group')
	if !known_group_id(id) { return error(unavailable) }
	access := v.access(actor, id)!
	if access == 'none' { return 'null' }
	if method == 'groupChoices' {
		query := field(args, 'query')
		if access != 'change' || args.len != 2 || query !is string { return error(unavailable) }
		return json2.encode(v.group_choices(actor, id, query.str())!)
	}
	if args.len != 1 { return error(unavailable) }
	row := v.row('group/' + id)!
	entries := v.selected_rows('groupMembersNamed.ofGroup', args)!
	mut members := []GroupMember{cap: entries.len}
	for item in entries {
		member := item.as_map()
		members << GroupMember{
			person:    str_field(member, 'person')
			name:      str_field(member, 'name')
			source:    encode(field(member, 'source'))
			removable: field(member, 'removable') == json2.Any(true)
		}
	}
	return json2.encode(GroupState{
		group:      id
		name:       str_field(row, 'name')
		managed_by: encode(field(row, 'managedBy'))
		can_change: access == 'change'
		members:    members
	})
}

struct PersonOption {
	row  PagePerson
	name []u16
}

fn person_order(a &PersonOption, b &PersonOption) int {
	order := compare_party_text(a.name, b.name)
	if order != 0 { return order }
	if a.row.person == b.row.person { return 0 }
	return if a.row.person < b.row.person { -1 } else { 1 }
}

fn matches_person(name string, words []string) !bool {
	if words.len == 0 { return true }
	own := nativeicu.picker_text(name)!.fields()
	for prefix in words {
		if !own.any(it.starts_with(prefix)) { return false }
	}
	return true
}

// Compute the caller's visible sites once for the entire picker. Only a
// person's own rows can offer them, even if the caller sees their group.
fn (v &PeopleView) group_choices(actor Actor, group string, query string) ![]PagePerson {
	p := v.projection(actor)!
	owner := v.owner_flag(actor.id)
	words := nativeicu.picker_text(query)!.fields()
	mut members := map[string]bool{}
	for key, doc in v.docs {
		if key.starts_with('member/' + group + '/') {
			members[str_field(doc.as_map(), 'person')] = true
		}
	}
	mut offered := map[string]bool{}
	if !owner {
		mut sites := map[string]bool{}
		mut rows := map[string][]roomroles.Grant{}
		for row in p.grants {
			if !v.live_place(row.at) { continue }
			if row.party.starts_with('person/') { rows[row.party] << row }
			sites[row.at] = true
		}
		for at, _ in sites {
			walk := v.walk(at)!
			if roomroles.decide(p.own, p.groups, walk, p.grants)!.role == 'none' { continue }
			for target, grants in rows {
				if target in offered || target.all_after('/') in members { continue }
				if roomroles.decide(target, [], walk, grants)!.role != 'none' {
					offered[target] = true
				}
			}
		}
	}
	mut prepared := []PersonOption{}
	for key, doc in v.docs {
		if !key.starts_with('person/') || !contracts.group_offered(true, owner, key in offered) {
			continue
		}
		person := str_field(doc.as_map(), 'person')
		name := str_field(doc.as_map(), 'name')
		if person !in members && matches_person(name, words)! {
			prepared << PersonOption{PagePerson{person, name}, nativeicu.folded_name(name)!}
		}
	}
	prepared.sort_with_compare(person_order)
	return prepared.map(it.row)
}
