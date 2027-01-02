module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

// Limit workers to group, session and invitation operations. Resolve
// the agent party using the authenticated worker ID.
fn (s &Instance) signed_action(actor Actor, method string) bool {
	if actor.kind != 'worker' { return s.signed_person(actor) }
	if method !in ['revokeInvite', 'scopeAccess', 'offeredWorkspaces', 'sessionGrants', 'takeBack',
		'groupAccess', 'groupSnapshot', 'groupChoices', 'addMember', 'removeMember', 'renameGroup'] || !label(actor.id) {
		return false
	}
	return s.signed_worker(actor)
}

fn (s &Instance) signed_worker(actor Actor) bool {
	if actor.kind != 'worker' || !label(actor.id) { return false }
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active { return false }
	for _, issued in s.issued {
		if issued == actor { return true }
	}
	return false
}

pub fn (t TestThings) remove_person(header string, person string, ctx context.Context) ! {
	reply := t.people_call(header, 'removePerson', encode({
		'person': json2.Any(person)
	}), ctx)!
	if reply != 'null' { return error(unavailable) }
}

// Recheck against the snapshot before the write, under the Chord writer
// lock, so a newly granted role cannot authorize its own publication.
struct PartyIntent {
	actor     Actor
	method    string
	workspace string
	person    string
	item      string
	invite    string
	remove    bool
}

fn (v &PeopleView) party_allowed(q PartyIntent) !bool {
	if q.actor.kind == 'worker' {
		if q.method != 'revokeInvite' || !v.live_place(q.workspace)
			|| (v.known(q.actor.id) && !v.live_place(q.actor.id)) {
			return false
		}
		agent := v.project_party('agent/' + q.actor.id)!
		row := v.row('invite/' + q.invite)!
		target := str_field(row, 'target')
		share := v.workspace_admin(agent, q.workspace)!
		same := str_field(row, 'workspace') == q.workspace
		pending := str_field(row, 'pending') != ''
		visible := target == '' || v.available_item(q.workspace, target)
		return contracts.party_revoke(share, same, true, q.remove, pending, visible)
	}
	if q.actor.kind != 'person' || q.actor.sign_in == '' { return false }
	key := 'person/' + q.person
	owner := v.owner_flag(q.actor.id)
	if q.method == 'removePerson' {
		row := v.row(key)!
		maker := thing_key(field(row, 'madeBy'), false)!
		return contracts.party_forget(owner, key in v.docs, q.person == v.machine || v.owner_flag(q.person),
			enrolled_person(maker))
	}
	if q.method != 'offerRole' || !v.live_place(q.workspace) { return false }
	projection := v.projection(q.actor)!
	share := v.share_item(projection, q.workspace, q.item)!
	together := share && !owner && v.meets(projection, key)!
	protected := q.item == '' && q.workspace == v.config.pi && v.owner_flag(q.person)
	return contracts.party_offer(share, key in v.docs, owner, together, protected)
}

fn (mut v PeopleView) party_change(actor Actor, method string, args map[string]json2.Any) !json2.Any {
	id := str_field(args, 'person')
	if !directory_id(id) { return error(unavailable) }
	check := PartyIntent{
		actor:     actor
		method:    method
		workspace: str_field(args, 'workspace')
		person:    id
		item:      str_field(args, 'thing')
	}
	if !v.party_allowed(check)! { return error(unavailable) }
	v.party_intent = check
	if method == 'removePerson' {
		if args.len != 1 { return error(unavailable) }
		v.retire_person(id)!
	} else {
		if args.len != 3 + int('thing' in args) || ('thing' in args && check.item == '') {
			return error(unavailable)
		}
		mut grant := {
			'workspace': json2.Any(check.workspace)
			'party':     directory_party(id)
			'role':      field(args, 'role')
			'source':    json2.Any({
				'kind': json2.Any('manual')
			})
			'by':        directory_party(actor.id)
		}
		if check.item != '' { grant['thing'] = check.item }
		v.write_role('setRole', grant, Actor{ kind: 'server' })!
	}
	return json2.Any(json2.null)
}
