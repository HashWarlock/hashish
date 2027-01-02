module testing

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

fn (v &PeopleView) manager(value json2.Any) !string {
	if value !is map[string]json2.Any { return error(unavailable) }
	row := value.as_map()
	match str_field(row, 'kind') {
		'plugin' { return thing_key(value, false)! }
		'people' {
			if row.len != 1 { return error(unavailable) }
			return 'people'
		}
		'workspace' {
			id := str_field(row, 'workspace')
			if row.len != 2 || !v.known(id) { return error(unavailable) }
			return 'workspace/' + id
		}
		else { return error(unavailable) }
	}
}

fn (mut v PeopleView) make_group(name string, manager json2.Any) !string {
	v.manager(manager)!
	if str_field(manager.as_map(), 'kind') == 'workspace' && !v.live_place(str_field(manager.as_map(), 'workspace')) {
		return error(unavailable)
	}
	if synced_manager(manager) != '' { return error(unavailable) }
	if !directory_name(name) { return error(unavailable) }
	id := v.new_id()!
	v.docs['group/' + id] = json2.Any({
		'group':     json2.Any(id)
		'name':      name
		'managedBy': manager
	})
	return id
}

fn named_source(origin json2.Any) bool {
	row := origin.as_map()
	return str_field(row, 'kind') == 'plugin' && 'name' in row
}

fn removable_member(origin json2.Any) bool {
	return contracts.people_remove_row(true, named_source(origin), str_field(origin.as_map(),
		'kind') == 'thing', false, false)
}

fn (mut v PeopleView) put_member(group string, person string, key string, origin json2.Any) {
	v.docs[member_key(group, person, key)] = json2.Any({
		'group':  json2.Any(group)
		'person': person
		'source': origin
	})
}

fn (mut v PeopleView) membership(method string, args map[string]json2.Any) ! {
	group := str_field(args, 'group')
	person := str_field(args, 'person')
	if 'group/' + group !in v.docs || 'person/' + person !in v.docs {
		return error(unavailable)
	}
	if method == 'removeMember' {
		if args.len != 2 { return error(unavailable) }
		prefix := 'member/' + group + '/' + person + '/'
		for name in v.docs.keys() {
			if name.starts_with(prefix) && removable_member(field(v.row(name)!, 'source')) {
				v.docs.delete(name)
			}
		}
		return
	}
	if args.len != 3 { return error(unavailable) }
	origin := field(args, 'source')
	key := thing_key(origin, false)!
	if synced_manager(origin) != '' { return error(unavailable) }
	if method == 'addToGroup' {
		v.put_member(group, person, key, origin)
	} else {
		v.docs.delete(member_key(group, person, key))
	}
}

// Replace just one provider's rows for this person. Reuse that provider's
// groups by name. Never prune another person's membership or an empty group.
fn (mut v PeopleView) source_groups(args map[string]json2.Any) ! {
	person := str_field(args, 'person')
	source := field(args, 'source')
	key := thing_key(source, false)!
	names := field(args, 'groups')
	if args.len != 3 || synced_manager(source) != '' || !named_source(source) || 'person/' + person !in v.docs
		|| names !is []json2.Any || names.as_array().len > 100 {
		return error(unavailable)
	}
	mut existing := map[string]string{}
	for name, doc in v.docs {
		if !name.starts_with('group/') { continue }
		row := doc.as_map()
		if v.manager(field(row, 'managedBy'))! == key {
			title := str_field(row, 'name')
			id := str_field(row, 'group')
			if id > existing[title] { existing[title] = id }
		}
	}
	mut wanted := map[string]bool{}
	for title in names.as_array() {
		if title !is string || !directory_name(title.str()) { return error(unavailable) }
		if title.str() !in existing { existing[title.str()] = v.make_group(title.str(), source)! }
		wanted[existing[title.str()]] = true
	}
	for name in v.docs.keys() {
		if !name.starts_with('member/') { continue }
		row := v.row(name)!
		if str_field(row, 'person') != person { continue }
		group := str_field(row, 'group')
		same := thing_key(field(row, 'source'), false)! == key
		if contracts.people_remove_row(false, false, false, same, group in wanted) {
			v.docs.delete(name)
		}
	}
	for group, _ in wanted { v.put_member(group, person, key, source) }
}

fn (mut v PeopleView) change(method string, args map[string]json2.Any, actor Actor) !json2.Any {
	if actor.kind != 'server' && method !in ['setOwner', 'setRole', 'unsetRole', 'takeBack'] {
		check := group_intent(method, args, actor)!
		if !v.allowed(check)! { return error(unavailable) }
		v.intent = check
	}
	match method {
		'createPerson' {
			name := str_field(args, 'name')
			origin := field(args, 'madeBy')
			if args.len != 2 || !directory_name(name) { return error(unavailable) }
			thing_key(origin, false)!
			person := v.new_id()!
			v.docs['person/' + person] = json2.Any({
				'person': json2.Any(person)
				'name':   name
				'owner':  false
				'madeBy': origin
			})
			return json2.Any(person)
		}
		'makeGroup', 'makeWorkspaceGroup' {
			if args.len != 2 { return error(unavailable) }
			manager := if method == 'makeGroup' {
				field(args, 'managedBy')
			} else {
				json2.Any({
					'kind':      json2.Any('workspace')
					'workspace': str_field(args, 'workspace')
				})
			}
			return json2.Any(v.make_group(str_field(args, 'name'), manager)!)
		}
		'renamePerson', 'renameGroup' {
			key := if method == 'renamePerson' { 'person' } else { 'group' }
			id := key + '/' + str_field(args, key)
			name := str_field(args, 'name')
			if args.len != 2 || !directory_name(name) { return error(unavailable) }
			mut row := v.row(id)!.clone()
			row['name'] = name
			v.docs[id] = json2.Any(row)
		}
		'elevate', 'takeBack' { v.elevation(method, args, actor)! }
		'setPrivate' { v.set_private(args)! }
		'setOwner' { v.set_owner(args, actor)! }
		'setRole', 'unsetRole' { v.write_role(method, args, actor)! }
		'addToGroup', 'removeFromGroup', 'removeMember' { v.membership(method, args)! }
		'addMember' {
			v.membership('addToGroup', {
				'group':  field(args, 'group')
				'person': field(args, 'person')
				'source': json2.Any({
					'kind': json2.Any('manual')
				})
			})!
		}
		'removeGroup' {
			if args.len != 2 || !v.live_place(str_field(args, 'workspace')) {
				return error(unavailable)
			}
			v.delete_group(str_field(args, 'group'))!
		}
		'setSourceGroups' { v.source_groups(args)! }
		else { return error(unavailable) }
	}
	return json2.Any(json2.null)
}
