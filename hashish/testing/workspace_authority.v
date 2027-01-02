module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.roomroles

// Retain identity and location only. A decision is a snapshot for display,
// never a credential. Recompute on the writer's original Chord revision.
struct WorkspaceIntent {
	actor   Actor
	at      string
	method  string
	item    string
	from    string
	to      string
	party   string
	closed  bool
	archive bool
	kind    string
}

fn workspace_operation(method string) int {
	return match method {
		'present', 'makes', 'activity', 'makeThing', 'makeWorkspace' { 1 }
		'raise' { 2 }
		'removeThing', 'moveThing', 'removeWorkspace', 'archiveWorkspace', 'moveWorkspace' { 3 }
		'setName', 'setOpensWith', 'renameThing', 'setView' { 4 }
		'hideThing', 'setShowsThings' { 5 }
		'setRole', 'unsetRole', 'makeGroup', 'setPrivate', 'invite', 'revokeInvite' { 6 }
		else { 0 }
	}
}

struct WorkspaceReader {
	viewer PeopleRoles
	rank   int
	worker bool
}

fn (v &PeopleView) workspace_reader(actor Actor, at string) !WorkspaceReader {
	p := v.group_projection(actor)!
	level := roomroles.decide(p.own, p.groups, v.walk(at)!, p.grants)!.role
	rank := roomroles.ranks.index(level)
	worker := actor.kind == 'worker'
	if !contracts.workspace_right(rank, worker, 1) { return error('forbidden/notGiven') }
	return WorkspaceReader{p, rank, worker}
}

fn (r WorkspaceReader) right(operation int) bool {
	return contracts.workspace_right(r.rank, r.worker, operation)
}

fn (v &PeopleView) check_assignment(q WorkspaceIntent, r WorkspaceReader) ! {
	key := q.party
	id := key.all_after('/')
	group := key.starts_with('group/')
	agent := key.starts_with('agent/')
	exists := if agent {
		v.live_place(id) && v.row_kind(id) == 'test.session'
	} else {
		key in v.docs
	}
	owner := !r.worker && v.owner_flag(q.actor.id)
	local := group && exists && str_field(field(v.row(key)!, 'managedBy').as_map(), 'workspace') == q.at
	offered := exists && ((owner && !agent) || local || v.meets(r.viewer, key)!)
	home := if q.item == '' { q.at } else { v.item_home(q.item) }
	protected := home == v.config.pi && q.item == '' && key.starts_with('person/') && v.owner_flag(id)
	outside := group && !v.permitted_party(home, key)
	match contracts.workspace_assignment(v.share_item(r.viewer, q.at, q.item)!, offered, protected, outside) {
		4 {}
		1 { return error('invalid/notOffered') }
		2 { return error('invalid/ownerRow') }
		3 { return error('invalid/groupOutsideSubtree') }
		else { return error('forbidden/notGiven') }
	}
}

fn (v &PeopleView) placement_check(q WorkspaceIntent, r WorkspaceReader) ! {
	hide := q.method == 'hideThing'
	move := q.method == 'moveThing'
	home := v.item_home(q.item)
	candidate := if hide {
		q.at != v.config.pi && v.available_item(v.parent_of(q.at), q.item)
	} else if move {
		home != '' && home == q.from && home != q.at && v.live_place(home)
	} else {
		home == q.at
	}
	guarded := q.method in ['hideThing', 'moveThing', 'removeThing'] && v.guarded_item(q.item)
	match contracts.placement_action(r.right(workspace_operation(q.method)), candidate, guarded, r.rank) {
		0 { return error('forbidden/notGiven') }
		1 {
			if hide { return error('invalid/fromAboveOnly') }
			return error('invalid/notHere')
		}
		2 { return error('forbidden/needsAdmin') }
		else {}
	}
	if move {
		origin := v.workspace_reader(q.actor, home) or { return error('invalid/mayNotMove') }
		if !contracts.placement_move(r.right(3), origin.right(3), v.share_item(origin.viewer, home, q.item)!, v.below(q.at, home), v.available_item(q.at, q.item)) {
			return error('invalid/mayNotMove')
		}
	}
}

fn (v &PeopleView) authorize_workspace(q WorkspaceIntent) ! {
	r := v.workspace_reader(q.actor, q.at)!
	if q.method == 'moveWorkspace' {
		v.check_relocation(q, r)!
		return
	}
	if !r.right(workspace_operation(q.method)) { return error('forbidden/notGiven') }
	match q.method {
		'makeThing', 'makeWorkspace' {
			if q.method == 'makeWorkspace' && !contracts.creation_private(r.worker, q.closed, r.rank) {
				return error('forbidden/makePrivateNeedsAdmin')
			}
			basis := v.creation_input(q.at, r)
			if !basis.permits(q.kind, q.method == 'makeWorkspace') {
				return basis.refusal(q.kind, q.method == 'makeWorkspace')
			}
		}
		'setRole', 'unsetRole' { v.check_assignment(q, r)! }
		'hideThing', 'moveThing', 'removeThing', 'renameThing', 'setView' {
			v.placement_check(q, r)!
			if q.method == 'removeThing' { v.check_removal(q.item)! }
		}
		'removeWorkspace' {
			if !contracts.workspace_cut(v.known(q.item), q.item == v.config.pi, true, v.parent_of(q.item) == q.at) {
				return error('invalid/notWorkspaceBelow')
			}
			v.check_kept_inside(q)!
		}
		'archiveWorkspace' {
			v.archive_plan(q.at, q.item, q.archive)!
			v.check_kept_inside(q)!
		}
		'setName', 'setPrivate', 'setShowsThings', 'makeGroup' {}
		else { return error(unavailable) }
	}
}

fn (d &PeopleDirectory) workspace_boundary(intent WorkspaceIntent, before &PeopleView, opened i64) ! {
	before.authorize_workspace(intent)!
	if !contracts.workspace_turn(d.host.signed_action(intent.actor, 'scopeAccess'), true, opened, before.now) {
		return error(unavailable)
	}
}

// The signed editor does not take a caller, timestamp, grant source or
// workspace-of-action from its JSON input.
pub fn (w HeldWorkspace) edit(method string, raw string, ctx context.Context) !string {
	return w.edit_with_receipt(method, raw, '', ctx)!
}

fn (w HeldWorkspace) edit_with_receipt(method string, raw string, receipt string, ctx context.Context) !string {
	args := thing_args(raw)!
	t := w.host.things_store(ctx)!
	d := t.service.directory or { return error(unavailable) }
	intent := parse_workspace_intent(w.actor, w.at, method, args)!
	mut creation := ?CreationTurn(none)
	if method in ['makeThing', 'makeWorkspace'] {
		permit := d.capture_creator(intent)!
		if permit.version != 0 {
			if receipt != '' { return error('invalid/args') }
			return t.create_signed(permit, args, ctx)!
		}
		creation = w.prepare_creation(d, intent, ctx)!
	}
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !host.tree.intact() || !host.signed_action(w.actor, 'scopeAccess') || thing_cancelled(ctx) {
		return error(unavailable)
	}
	mut v := d.load(false)!
	if method == 'moveWorkspace' { v.creators = d.registered_choices() }
	if turn := creation {
		r := v.workspace_reader(w.actor, w.at)!
		if !contracts.creation_turn(v.creation_input(w.at, r).permits(intent.kind, intent.method == 'makeWorkspace'), d == turn.binding, d.settings.kind_versions[intent.kind] == turn.generation, thing_cancelled(ctx)) {
			return error(unavailable)
		}
	}
	d.workspace_boundary(intent, v, v.now)!
	pending := v.place_receipt(intent, receipt, args)!
	if pending.id != '' { return encode(pending.id) }
	v.workspace_intent = intent
	result := v.edit_workspace(intent, args)!
	v.remember_place(pending, result)!
	v.validate()!
	d.publish(v, ctx)!
	return encode(result)
}
