module testing

import hashish.internal.contracts
import hashish.internal.model { encode, field, sorted_keys, str_field }
import hashish.internal.roomroles
import json2

// Index the authorized path once by party, including memberships. The
// directory can contain many people who have no row anywhere on this path.
fn (v &PeopleView) sharing_scope(actor Actor, p PeopleRoles, walk []roomroles.Step, at string, on string, manager bool) ReadShare {
	mut indexed := map[string][]roomroles.Grant{}
	mut stored := map[string][]roomroles.Grant{}
	mut places := map[string]bool{}
	for step in walk { places[step.at] = true }
	if on != '' { places[on] = true }
	for grant in p.grants {
		if grant.at !in places { continue }
		indexed[grant.party] << grant
		if role_key(grant.at, grant.party) in v.docs {
			stored[grant.party] << roomroles.Grant{ ...grant, elevated: false }
		}
	}
	mut members := map[string][]string{}
	for key, doc in v.docs {
		if !key.starts_with('member/') { continue }
		row := doc.as_map()
		person := 'person/' + str_field(row, 'person')
		group := 'group/' + str_field(row, 'group')
		if group !in members[person] { members[person] << group }
	}
	for person in members.keys() { members[person].sort() }
	return ReadShare{
		at:      at
		reader:  p
		walk:    walk
		stored:  stored
		indexed: indexed
		actor:   actor
		on:      on
		home:    v.item_home(on)
		manager: manager
		members: members
	}
}

fn (r ReadShare) target() string {
	return if r.on == '' { r.at } else { r.on }
}

fn (r ReadShare) keys() []string {
	return sorted_keys(r.indexed.keys())
}

// Keep the reader's full projection for agent labels at other sessions.
// A single party's role walk needs only its own and its groups' grants.
fn (r ReadShare) rows_for(key string, index map[string][]roomroles.Grant) []roomroles.Grant {
	if r.members[key].len == 0 { return index[key] }
	mut result := index[key].clone()
	for group in r.members[key] { result << index[group] }
	return result
}

fn (r ReadShare) role(key string, grants []roomroles.Grant) !roomroles.Answer {
	if r.on == '' { return roomroles.decide(key, r.members[key], r.walk, grants)! }
	return roomroles.decide_item(key, r.members[key], r.walk, grants, r.on, r.home)!
}

fn share_setter(source json2.Any, mut named []string) {
	row := source.as_map()
	match str_field(row, 'kind') {
		'person' { named << 'person/' + str_field(row, 'person') }
		'agent' { named << 'agent/' + str_field(row, 'session') }
		else {}
	}
}

// A thing-only grant exposes a name in Share, never a route to the
// person's page without presence or the group's page without access.
fn (v &PeopleView) share_opens(r ReadShare, key string) !bool {
	return v.share_route(r, key, r.on != '')!
}

fn (v &PeopleView) share_route(r ReadShare, key string, needs_presence bool) !bool {
	agent := key.starts_with('agent/')
	mut direct := false
	mut member := false
	mut home := false
	if needs_presence && !agent {
		here := ReadShare{ ...r, on: '', home: '' }
		present := here.role(key, r.rows_for(key, r.indexed))!.role != 'none'
		direct = present && r.stored[key].any(it.at != r.on)
		if !direct && key.starts_with('person/') && present {
			for group in r.members[key] {
				if here.role(group, r.indexed[group])!.role != 'none' && v.access(r.actor, group.all_after('/'))! != 'none' {
					member = true
					break
				}
			}
		} else if !direct && key.starts_with('group/') {
			manager := field(v.row(key)!, 'managedBy').as_map()
			place := if str_field(manager, 'kind') == 'workspace' {
				str_field(manager, 'workspace')
			} else {
				v.config.pi
			}
			// A meeting elsewhere does not make a group visible at home.
			if r.at == place {
				access := v.access(r.actor, key.all_after('/'))!
				home = access == 'change' || (access == 'see' && (key in r.reader.groups || (r.actor.kind == 'person' && v.owner_flag(r.actor.id))))
			}
		}
	}
	return contracts.sharing_opens(agent, needs_presence, direct, member, home)
}

// Removing an own role never removes an independent temporary elevation.
fn (r ReadShare) inherited(key string) !string {
	if !r.manager { return error(unavailable) }
	mut grants := []roomroles.Grant{}
	for grant in r.rows_for(key, r.indexed) {
		if grant.at != r.target() || grant.party != key {
			grants << grant
		} else if grant.elevated {
			grants << roomroles.Grant{ ...grant, role: 'none', extras: []string{} }
		}
	}
	answer := r.role(key, grants)!
	if answer.role == 'none' { return 'null' }
	return encode({
		'role': json2.Any(answer.role)
		'from': relative_site(answer.at, r.on)
	})
}

fn (v &PeopleView) leaving_entry(r ReadShare, key string) !ShareEntry {
	if key !in r.stored { return ShareEntry{} }
	mut walk := r.walk.clone()
	walk[0] = roomroles.Step{r.at, true}
	grants := r.rows_for(key, r.indexed)
	prior := r.role(key, grants)!
	after := roomroles.decide(key, r.members[key], walk, grants)!
	if !contracts.sharing_loses(r.manager, roomroles.ranks.index(prior.role), roomroles.ranks.index(after.role)) {
		return ShareEntry{}
	}
	row := v.share_row(r, key)!
	if row.len == 0 { return ShareEntry{} }
	mut out := map[string]json2.Any{}
	for name in ['partyKey', 'party', 'name', 'unnamed', 'role'] { out[name] = field(row, name) }
	return ShareEntry{ row: out }
}
