module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, sorted_keys, str_field }
import hashish.internal.roomroles
import json2

pub struct WorkspaceLostThing {
pub:
	thing string
	kind  string
	name  string
}

pub struct WorkspaceGroupUses {
pub:
	roles   int
	invites int
}

// Trusted readers get identifiers for one snapshot. Archived places and
// items outside the moving subtree are absent from the membership lists.
pub struct WorkspaceMoveScope {
pub:
	lost       []string
	workspaces []string
	things     []string
}

pub struct WorkspaceChoiceLabel {
pub:
	namespace string
	key       string
	params    []string
}

pub struct WorkspaceChoiceCount {
pub:
	thing string
	what  WorkspaceChoiceLabel
	count int
}

pub type WorkspaceMoveReader = fn (WorkspaceMoveScope, context.Context) ![]WorkspaceChoiceCount

pub struct WorkspaceMoveReport {
pub:
	things            []WorkspaceLostThing
	unseen_things     int @[json: 'unseenThings']
	parties           []map[string]json2.Any
	unseen_parties    int                @[json: 'unseenParties']
	group_uses        WorkspaceGroupUses @[json: 'groupUses']
	choices           []WorkspaceChoiceCount
	archived_left_out bool @[json: 'archivedLeftOut']
}

pub fn (report WorkspaceMoveReport) takes_nothing() bool {
	return contracts.move_empty(report.things.len, report.unseen_things, report.parties.len,
		report.unseen_parties, report.group_uses.roles, report.group_uses.invites, report.choices.len)
}

// An offer at the picker is provisional. Both the preview and the
// committed move are checked against all three workspaces independently.
pub fn (w HeldWorkspace) move_candidate(child string, destination WorkspaceChild, can_move bool) bool {
	return label(child) && label(destination.workspace) && contracts.move_candidate(can_move,
		destination.leaf, destination.workspace == w.at, child == destination.workspace)
}

fn (v &PeopleView) move_kind(at string) bool {
	if at == v.config.pi { return true }
	kind := v.row_kind(at)
	if 'registered' in v.workspace_row(at) { return v.creators[kind].workspace }
	return kind == 'test.chat' || (workspace_maker(kind) && v.maker_installed(kind))
}

fn (v &PeopleView) check_relocation(q WorkspaceIntent, r WorkspaceReader) !int {
	to := v.workspace_reader(q.actor, q.to) or { return error('forbidden/mayNotMoveWorkspace') }
	child := v.workspace_reader(q.actor, q.item) or { return error('forbidden/mayNotMoveWorkspace') }
	ok := contracts.move_authorized(r.right(3), to.right(3), child.right(6))
	if !ok { return error('forbidden/mayNotMoveWorkspace') }
	result := contracts.move_outcome(ok, q.item != v.config.pi && v.parent_of(q.item) == q.at,
		q.at == q.to, v.below(q.to, q.item), v.move_kind(q.item),
		v.move_kind(q.to) && v.can_hold(q.to))
	match result {
		1 { return error('invalid/notWorkspaceBelow') }
		3 { return error('invalid/moveIntoItself') }
		4 { return error('invalid/notMovedHere') }
		6 { return error('invalid/leafHoldsNoWorkspaces') }
		2, 5 { return result }
		else { return error('forbidden/mayNotMoveWorkspace') }
	}
}

fn (v &PeopleView) relocation_items(q WorkspaceIntent, r WorkspaceReader) !([]string, []WorkspaceLostThing, int) {
	mut lost := []string{}
	mut visible := []WorkspaceLostThing{}
	mut hidden := 0
	mut replacements := map[string]bool{}
	mut ids := []string{}
	for key, doc in v.docs {
		if !key.starts_with('thing/') { continue }
		id := key.all_after('/')
		ids << id
		kind := str_field(doc.as_map(), 'kind')
		if v.single_kind(kind) && v.available_item(q.to, id) { replacements[kind] = true }
	}
	ids.sort()
	for id in ids {
		kind := v.row_kind(id)
		if v.boards_absent && kind in ['test.board', 'test.guard'] { continue }
		// New session agents receive participant rights on things.
		agents, _ := v.policy_ticks(kind, 2, true)
		if !contracts.move_loses_item(v.item_home(id) != q.item, v.available_item(q.item, id),
			kind in replacements, v.available_item(q.to, id), agents.len != 0) {
			continue
		}
		lost << id
		mut readable := false
		if v.available_item(q.at, id) {
			role := v.on_item(r.viewer, q.at, id)!.role
			ticks, _ := v.policy_ticks(kind, roomroles.ranks.index(role), r.worker)
			readable = ticks.len != 0
		}
		if contracts.move_disclosure(true, readable) == 2 {
			visible << WorkspaceLostThing{id, kind, str_field(v.row('thing/' + id)!, 'name')}
		} else {
			hidden++
		}
	}
	return lost, visible, hidden
}

// Compare the old and proposed walks using the same role rows. Rows at
// the moving place travel with it. Only parties above it are candidates.
fn (v &PeopleView) relocation_parties(q WorkspaceIntent, r WorkspaceReader) !([]map[string]json2.Any, int) {
	source := v.sharing_scope(q.actor, r.viewer, v.walk(q.at)!, q.at, '', false)
	prior := v.walk(q.item)!
	mut after := [prior[0]]
	after << v.walk(q.to)!
	mut visible := []map[string]json2.Any{}
	mut hidden := 0
	for key in source.keys() {
		old := roomroles.decide(key, source.members[key], prior, r.viewer.grants)!.role
		new_role := roomroles.decide(key, source.members[key], after, r.viewer.grants)!.role
		if !contracts.move_loses_party(true, old != 'none', new_role != 'none') { continue }
		mut row := v.share_row(source, key)!
		if contracts.move_disclosure(true, row.len > 0) == 1 {
			hidden++
			continue
		}
		// MoveReport includes only the common share-row fields.
		row.delete('owner')
		row.delete('extrasHere')
		row.delete('elevation')
		visible << row
	}
	return visible, hidden
}

fn (v &PeopleView) move_members(root string, lost []string) (WorkspaceMoveScope, bool) {
	mut branches := []string{}
	mut archived := false
	for at in v.workspace_ids() {
		if !v.known(at) || !v.below(at, root) { continue }
		if v.live_place(at) { branches << at } else { archived = true }
	}
	branches.sort()
	mut things := []string{}
	for key in sorted_keys(v.docs.keys()) {
		if key.starts_with('thing/') && v.item_home(key.all_after('/')) in branches {
			things << key.all_after('/')
		}
	}
	return WorkspaceMoveScope{lost, branches, things}, archived
}

fn (v &PeopleView) relocation_preview(q WorkspaceIntent, r WorkspaceReader, ctx context.Context) !WorkspaceMoveReport {
	if v.check_relocation(q, r)! == 2 { return WorkspaceMoveReport{} }
	_, raw := v.propose_relocation(q.item, q.to)!
	uses := raw.as_map()
	lost, visible, hidden := v.relocation_items(q, r)!
	parties, unseen := v.relocation_parties(q, r)!
	scope, archived := v.move_members(q.item, lost)
	mut choices := []WorkspaceChoiceCount{}
	for read in v.config.move_references {
		if thing_cancelled(ctx) { return error(unavailable) }
		// A broken contribution must fail the report, never silently
		// change a warning into "nothing will be lost".
		result := read(scope, ctx) or { return error('unavailable/moveChoices') }
		for part in result {
			if !contracts.move_reference(part.thing in lost, part.count, label(part.what.namespace)
				&& label(part.what.key) && part.what.params.all(directory_name(it))) {
				return error('unavailable/moveChoices')
			}
			choices << part
		}
	}
	return WorkspaceMoveReport{
		things:            visible
		unseen_things:     hidden
		parties:           parties
		unseen_parties:    unseen
		group_uses:        WorkspaceGroupUses{field(uses, 'roles').int(), field(uses, 'invites').int()}
		choices:           choices
		archived_left_out: archived
	}
}

// Read contributions outside the directory lock. A reload, role change
// or intervening edit invalidates the entire answer, including an error.
pub fn (w HeldWorkspace) move_report(child string, to string, ctx context.Context) !WorkspaceMoveReport {
	if !label(child) || !label(to) { return error(unavailable) }
	q := WorkspaceIntent{ actor: w.actor, at: w.at, method: 'moveWorkspace', item: child, to: to }
	v, r, read, d := w.read_workspace(ctx)!
	mut failure := ''
	report := v.relocation_preview(q, r, ctx) or {
		failure = err.msg()
		WorkspaceMoveReport{}
	}
	_, access, latest, current := w.read_workspace(ctx)!
	if !contracts.move_current(current == d, latest.serial == read.serial,
		latest.generation == read.generation, latest.opened >= read.opened,
		access.viewer == r.viewer && access.rank == r.rank, thing_cancelled(ctx)) {
		return error(unavailable)
	}
	if failure != '' { return error(failure) }
	return report
}
