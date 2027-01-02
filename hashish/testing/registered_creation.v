module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.roomroles
import json2

// Check the signed identity before using directory data and again on
// the writer. The Chord commit also replays the intent against the
// original rows and the clock at publication.
fn (d &PeopleDirectory) check_creator(mut v PeopleView, permit CreatorPermit, by json2.Any, final bool) ! {
	if permit.version == 0 { return }
	q := permit.intent
	same := q.actor.kind == 'person' && by == directory_party(q.actor.id) && d.host.signed_action(q.actor, 'scopeAccess')
	v.creators = d.registered_choices()
	mut reason := ''
	if same { v.authorize_workspace(q) or { reason = err.msg() } }
	match contracts.composite_access(true, same, reason == '', final) {
		0 { v.workspace_intent = q }
		2 { return error(reason) }
		3 { return error('forbidden/mayNotMake') }
		else { return error(unavailable) }
	}
}

// Only the commit needs the full offer. Preflight and the final
// Chord fence check the requested pair without materializing a menu.
fn (d &PeopleDirectory) confirm_offer(v &PeopleView, q WorkspaceIntent) ! {
	reader := v.workspace_reader(q.actor, q.at)!
	basis := v.creation_input(q.at, reader)
	mut jobs := d.settings.jobs
	jobs.stats.commit_offers++
	if q.kind !in basis.catalog.offers(basis.here, basis.rank, basis.worker, basis.occupied) {
		return error('forbidden/mayNotMake')
	}
}

// A registry snapshot is not a capability. A signed request also needs
// its bound actor, the current row permissions and an unchanged entry.
struct CreatorPermit {
	intent  WorkspaceIntent
	version u64
}

fn (d &PeopleDirectory) registered_choices() map[string]roomroles.CreationKind {
	mut choices := map[string]roomroles.CreationKind{}
	for name, k in d.settings.jobs.spaces {
		if k.people {
			choices[name] = roomroles.CreationKind{ name: name, audience: 2, workspace: true, people: 3, agents: 3, leaf: k.leaf }
		}
	}
	for name, entry in d.available_makers().kinds {
		k := entry.kind
		if k.people {
			choices[name] = roomroles.CreationKind{ name: name, audience: 2, people: entry.minimum, agents: 3, single: k.single, below: k.applies_only_below }
		}
	}
	return choices
}

fn (d &PeopleDirectory) capture_creator(q WorkspaceIntent) !CreatorPermit {
	d.gate.lock()
	defer { d.gate.unlock() }
	if entry := d.settings.jobs.spaces[q.kind] {
		if entry.people {
			if q.method != 'makeWorkspace' { return error('forbidden/mayNotMake') }
			return CreatorPermit{q, entry.registration}
		}
	}
	if entry := d.available_makers().kinds[q.kind] {
		if entry.kind.people {
			if q.method != 'makeThing' { return error('forbidden/mayNotMake') }
			return CreatorPermit{q, entry.registration}
		}
	}
	return CreatorPermit{}
}

fn (t TestThings) create_signed(permit CreatorPermit, args map[string]json2.Any, ctx context.Context) !string {
	q := permit.intent
	if q.actor.kind != 'person' { return error('forbidden/makePeopleOnly') }
	if q.method == 'makeWorkspace' {
		mut input := args.clone()
		input['workspace'] = q.at
		input['by'] = directory_party(q.actor.id)
		return t.create_workspace(input, permit, ctx)!
	}
	id := t.run_registered(ServerMake{
		kind:      q.kind
		workspace: q.at
		name:      str_field(args, 'name')
		input:     encode(field(args, 'input'))
	}, permit, ctx)!
	return encode(id)
}
