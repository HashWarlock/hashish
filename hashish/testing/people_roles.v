module testing

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

fn enrolled_person(source string) bool {
	return source.starts_with('plugin/pi.things/enrollment/')
}

fn (mut v PeopleView) owner_grant(person string) {
	v.system_grant(v.config.pi, 'person/' + person, directory_party(person), 'admin', 'owner')
}

// Only trusted creation and owner transitions may mint these rows.
// Persist the same source and approver, including a maker's actual party.
fn (mut v PeopleView) system_grant(at string, key string, party json2.Any, role string, reason string) {
	system := json2.Any({
		'kind': json2.Any('system')
		'as':   reason
	})
	v.docs[role_key(at, key)] = json2.Any({
		'at':     json2.Any(at)
		'party':  party
		'role':   role
		'extras': []json2.Any{}
		'source': system
		'by':     system
	})
}

fn (mut v PeopleView) set_owner(args map[string]json2.Any, actor Actor) ! {
	id := str_field(args, 'person')
	wanted := field(args, 'owner')
	if args.len != 2 || wanted !is bool { return error(unavailable) }
	name := 'person/' + id
	mut person := v.row(name)!.clone()
	source := thing_key(field(person, 'madeBy'), false)!
	decision := contracts.people_owner_change(actor.kind == 'server', actor.kind == 'person'
		&& v.owner_flag(actor.id), name in v.docs, id == v.machine, enrolled_person(source),
		v.owner_flag(id), wanted)
	match decision {
		1 { return }
		2 { v.owner_grant(id) }
		3 { v.docs.delete(role_key(v.config.pi, name)) }
		else { return error(unavailable) }
	}
	person['owner'] = wanted
	v.docs[name] = json2.Any(person)
}

fn (v &PeopleView) permitted_party(at string, key string) bool {
	if key.starts_with('agent/') {
		session := key.all_after('/')
		return label(session) && session != v.config.pi && 'removed/' + session !in v.docs
	}
	row := v.docs[key] or { return false }
	if key.starts_with('person/') { return true }
	if !key.starts_with('group/') { return false }
	manager := field(row.as_map(), 'managedBy').as_map()
	return str_field(manager, 'kind') != 'workspace' || v.below(at, str_field(manager, 'workspace'))
}

// The signed-in Share path targets Pi. Only trusted setup may name a
// different workspace, grant on an available board or supply provenance.
fn (mut v PeopleView) write_role(method string, args map[string]json2.Any, actor Actor) ! {
	server := actor.kind == 'server'
	place := if server { str_field(args, 'workspace') } else { v.config.pi }
	item := 'thing' in args
	at := if item { str_field(args, 'thing') } else { place }
	if item && (!server || !v.available_item(place, at)) { return error(unavailable) }
	home := if item { v.item_home(at) } else { place }
	party := field(args, 'party')
	key := thing_key(party, true)!
	if key.starts_with('agent/') && v.known(key.all_after('/'))
		&& !v.live_place(key.all_after('/')) {
		return error(unavailable)
	}
	if server && key.starts_with('group/') && key in v.docs && !v.permitted_party(home, key) {
		return error('invalid/groupOutsideSubtree')
	}
	protected := key.starts_with('person/') && v.owner_flag(key.all_after('/'))
	if !contracts.people_role_write(server || (actor.kind == 'person' && v.owner_flag(actor.id)),
		v.live_place(place), key in v.docs || (server && key.starts_with('agent/')), v.permitted_party(home, key), at == v.config.pi, protected) {
		return error(unavailable)
	}
	name := role_key(at, key)
	if method == 'unsetRole' {
		if args.len != 1 + int(server) + int(item) { return error(unavailable) }
		v.docs.delete(name)
		return
	}
	role := str_field(args, 'role')
	if !v.roster_allows(key, name, role)! { return error(unavailable) }
	if (role != 'none' && role !in directory_rungs)
		|| args.len != 2 + 3 * int(server) + int(server && 'extras' in args) + int(item) {
		return error(unavailable)
	}
	if 'extras' in args {
		extras := field(args, 'extras')
		if extras !is []json2.Any || extras.as_array().len != 0 { return error(unavailable) }
	}
	source := if server {
		field(args, 'source')
	} else {
		json2.Any({
			'kind': json2.Any('manual')
		})
	}
	by := if server { field(args, 'by') } else { directory_party(actor.id) }
	for value in [source, by] {
		origin := thing_key(value, false)!
		if origin.starts_with('system/') { return error(unavailable) }
	}
	if role != 'none' && key.starts_with('agent/') {
		v.close_session(key.all_after('/'), home)!
	}
	v.docs[name] = json2.Any({
		'at':     json2.Any(at)
		'party':  party
		'role':   role
		'extras': []json2.Any{}
		'source': source
		'by':     by
	})
}
