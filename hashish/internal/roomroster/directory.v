module roomroster

import hashish.internal.auth
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field, strings_any }
import hashish.internal.storage { RosterGroup, RosterPerson }
import json2

const invalid = 'Invalid Radius directory response'

pub struct Directory {
pub:
	people []RosterPerson
	groups []RosterGroup
	people_ok bool
	memberships_ok bool
	groups_ok bool
}

struct Members {
	people []RosterPerson
	links map[string][]string
	valid bool
}

fn entries(answer map[string]json2.Any, key string) ![]json2.Any {
	if field(answer, 'ok') != json2.Any(true) { return error(invalid) }
	items := field(answer, key)
	if items !is []json2.Any { return error(invalid) }
	return items
}

fn valid_id(value string) bool {
	return value.len in 1 .. 513 && value.trim_space() != ''
		&& !value.bytes().any(it < 32 || it == 127)
}

fn name_for(value string, truncate bool) !string {
	text := value.trim_space()
	if text == '' || text.bytes().any(it < 32 || it == 127) { return error(invalid) }
	mut units := 0
	mut count := 0
	for c in text.runes_iterator() {
		units += if c > 65535 { 2 } else { 1 }
		if units > 200 {
			if !truncate { return error(invalid) }
			return text.runes()[..count].string()
		}
		count++
	}
	return text
}

// Stable across organizations, never across issuers. A display name or
// matching email cannot link an account or supply a product permission.
fn read_members(issuer string, owner string, answer map[string]json2.Any) !Members {
	rows := entries(answer, 'members')!
	if !contracts.roster_limits(rows.len, 0, 0) { return error(invalid) }
	mut people := []RosterPerson{}
	mut seen := map[string]bool{}
	mut links := map[string][]string{}
	mut valid := true
	mut count := 0
	for row in rows {
		if row !is map[string]json2.Any { return error(invalid) }
		subject := str_field(row, 'user_id')
		email := str_field(row, 'email')
		if 'display_name' in row && field(row, 'display_name') !is string { return error(invalid) }
		preferred := str_field(row, 'display_name').trim_space()
		name := name_for(if preferred == '' { email } else { preferred }, true)!
		id := auth.Identity{issuer, subject}.principal() or { return error(invalid) }
		decision := contracts.roster_member(valid_id(subject) && email != '', id !in seen, id == owner)
		if decision < 0 { return error(invalid) }
		seen[id] = true
		if decision == 1 { people << RosterPerson{id, name} }
		membership := field(row, 'groups')
		if membership !is []json2.Any {
			valid = false
			continue
		}
		mut assigned := map[string]bool{}
		for group in membership.as_array() {
			count++
			if group !is map[string]json2.Any { valid = false; continue }
			key := str_field(group.as_map(), 'id')
			if !valid_id(key) || !contracts.roster_limits(rows.len, 0, count) {
				valid = false
				continue
			}
			if decision == 1 && key !in assigned {
				links[key] << id
				assigned[key] = true
			}
		}
	}
	return Members{people, links, valid}
}

fn read_groups(source string, members Members, answer map[string]json2.Any) ![]RosterGroup {
	rows := entries(answer, 'groups')!
	if !members.valid || !contracts.roster_limits(members.people.len, rows.len, 0) {
		return error(invalid)
	}
	mut groups := []RosterGroup{}
	mut seen := map[string]bool{}
	for row in rows {
		if row !is map[string]json2.Any { return error(invalid) }
		key := str_field(row, 'id')
		if !valid_id(key) || key in seen { return error(invalid) }
		seen[key] = true
		name := name_for(str_field(row, 'name'), false)!
		id := digest(strings_any([source, key]))
		groups << RosterGroup{id, name, members.links[key]}
	}
	return groups
}

// Both GETs must succeed for any group access. An independently valid
// people list remains useful even when membership cannot be established.
pub fn refresh(identity auth.Identity, organization string, source string) Directory {
	owner := identity.principal() or { return Directory{} }
	response := auth.radius_list(owner, organization, 'members') or { return Directory{} }
	members := read_members(identity.issuer, owner, response) or { return Directory{} }
	partial := Directory{people:members.people, people_ok:true, memberships_ok:members.valid}
	if !members.valid { return partial }
	list := auth.radius_list(owner, organization, 'groups') or { return partial }
	groups := read_groups(source, members, list) or { return partial }
	return Directory{...partial, groups:groups, groups_ok:true}
}
