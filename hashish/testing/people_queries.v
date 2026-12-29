module testing

import hashish.internal.contracts
import hashish.internal.model { encode, field, sorted_keys, str_field }
import json2

// Use the table's primary key order. A source's digest in a storage key
// is an implementation detail, never its display or pagination order.
fn (v &PeopleView) selected_rows(method string, args map[string]json2.Any) ![]json2.Any {
	if method in ['workspaces.one', 'workspaces.children'] {
		return v.workspace_list(method, args)!
	}
	person := str_field(args, 'person')
	group := str_field(args, 'group')
	at := str_field(args, 'at')
	party := str_field(args, 'partyKey')
	mut matches := map[string]json2.Any{}
	for name, doc in v.docs {
		row := doc.as_map()
		match method {
			'things.one', 'things.ofMaker', 'places.one', 'places.here' {
				if !name.starts_with('thing/') || !v.live_place(str_field(row, 'workspace')) {
					continue
				}
				id := str_field(row, 'thing')
				if method.ends_with('.one') && id != str_field(args, 'thing') { continue }
				if method == 'places.here' && str_field(row, 'workspace') != str_field(args, 'workspace') {
					continue
				}
				if method == 'things.ofMaker' && (str_field(row, 'kind') != str_field(args, 'kind')
					|| thing_key(field(row, 'by'), false)! != str_field(args, 'sourceKey')) {
					continue
				}
				if method.starts_with('things.') {
					matches[id] = json2.Any({
						'thing':  json2.Any(id)
						'kind':   field(row, 'kind')
						'name':   field(row, 'name')
						'view':   str_field(row, 'view')
						'madeBy': field(row, 'by')
						'madeAt': field(row, 'madeAt')
						'kept':   json2.null
					})
				} else {
					matches[id] = json2.Any({
						'thing':     json2.Any(id)
						'kind':      field(row, 'kind')
						'name':      field(row, 'name')
						'workspace': field(row, 'workspace')
					})
				}
			}
			'switches.here' {
				if name.starts_with('switch/') && str_field(row, 'workspace') == str_field(args, 'workspace')
					&& v.live_place(str_field(row, 'workspace')) {
					id := str_field(row, 'thing')
					matches[id] = json2.Any({
						'workspace': field(row, 'workspace')
						'item':      json2.Any({
							'kind':  json2.Any('thing')
							'thing': id
						})
						'shown':     field(row, 'shown')
					})
				}
			}
			'persons.one', 'persons.all' {
				if name.starts_with('person/') && (method == 'persons.all' || name == 'person/' + person) {
					matches[name] = doc
				}
			}
			'groups.one' {
				if name == 'group/' + group { matches[name] = doc }
			}
			'roles.at', 'roles.ofParty', 'elevations.at', 'elevations.ofParty' {
				prefix := if method.starts_with('roles.') { 'role/' } else { 'elevation/' }
				if !name.starts_with(prefix) { continue }
				if prefix == 'elevation/' && v.elevation_phase(row)! != 2 { continue }
				key := thing_key(field(row, 'party'), true)!
				if method.ends_with('.at') && str_field(row, 'at') == at {
					matches[key] = doc
				} else if method.ends_with('.ofParty') && key == party {
					matches[str_field(row, 'at')] = doc
				}
			}
			'groupMembers.ofPerson', 'groupMembersNamed.ofGroup' {
				if !name.starts_with('member/') { continue }
				member := str_field(row, 'person')
				id := str_field(row, 'group')
				source := field(row, 'source')
				key := thing_key(source, false)!
				if method == 'groupMembers.ofPerson' && member == person {
					mut shown := row.clone()
					shown.delete('by')
					matches[id + '/' + key] = json2.Any(shown)
				} else if method == 'groupMembersNamed.ofGroup' && id == group {
					matches[member + '/' + key] = json2.Any({
						'person':    json2.Any(member)
						'name':      field(v.row('person/' + member)!, 'name')
						'source':    source
						'removable': removable_member(source)
					})
				}
			}
			else { return error(unavailable) }
		}
	}
	mut rows := []json2.Any{cap: matches.len}
	for key in sorted_keys(matches.keys()) { rows << matches[key]! }
	return rows
}

// A different revision invalidates the cursor. TestThings.read discards
// any earlier pages on failure, so a role change cannot mix snapshots.
fn (v &PeopleView) page(q ThingRequest, args map[string]json2.Any) !string {
	rows := v.selected_rows(q.method, args)!
	prefix := v.before.revision.str() + '/'
	offset := if q.after == '' { 0 } else { q.after.all_after('/').int() }
	same := q.after == '' || (offset > 0 && q.after == prefix + offset.str())
	end := contracts.people_cursor(same, offset, rows.len, q.limit)
	if end < 0 { return error(unavailable) }
	mut result := {
		'items': json2.Any(rows[offset..end].clone())
	}
	if end < rows.len { result['next'] = prefix + end.str() }
	return encode(result)
}
