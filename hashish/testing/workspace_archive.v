module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

fn (v &PeopleView) archive_watermark() !i64 {
	if row := v.docs['archiveClock'] {
		return people_time(field(row.as_map(), 'last'))!
	}
	// Older fixture directories used the revision as a stamp.
	mut last := i64(0)
	for key, doc in v.docs {
		if !key.starts_with('archive/') { continue }
		stamp := people_time(field(doc.as_map(), 'stamp'))!
		if stamp > last { last = stamp }
	}
	return last
}

fn (mut v PeopleView) next_archive() !i64 {
	stamp := contracts.archive_stamp(v.archive_watermark()!, v.now)
	if stamp == 0 { return error(unavailable) }
	v.docs['archiveClock'] = json2.Any({
		'last': json2.Any(stamp)
	})
	return stamp
}

fn (v &PeopleView) pending_in(at string) bool {
	for key, doc in v.docs {
		if !key.starts_with('made/') { continue }
		origin := str_field(doc.as_map(), 'workspace')
		home := v.item_home(key.all_after('/'))
		if contracts.archive_held(true, v.live_place(origin) && v.below(origin, at),
			v.live_place(home) && v.below(home, at)) {
			return true
		}
	}
	return false
}

// The signed writer and trusted test store use the same structural
// decision. Wrong location takes priority over pending creation.
fn (v &PeopleView) archive_plan(parent string, at string, wanted bool) !int {
	eligible := at != parent && at != v.config.pi && v.known(at) && (v.live_place(parent) || (wanted && !v.live_place(at) && v.known(parent)))
	if !eligible { return error('invalid/notWorkspaceBelow') }
	direct := v.parent_of(at)
	mut nearest := direct
	for !v.live_place(nearest) { nearest = v.parent_of(nearest) }
	above := v.below(at, parent)
	choice := contracts.item_archive(eligible, parent == direct, above, nearest == parent, !v.live_place(at), wanted)
	action := contracts.archive_action(choice, eligible && above && !wanted, choice == 2 && v.pending_in(at))
	match action {
		1, 2, 3 { return action }
		4 { return error('invalid/restoreFromNearest') }
		5 { return error('invalid/stillMaking') }
		else { return error('invalid/notWorkspaceBelow') }
	}
}

// Only the trusted fixture can inspect an archived line. Zero is live.
// Signed views still deny an archived place and everything below it.
pub fn (t TestThings) archived_at(workspace string, ctx context.Context) !i64 {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	v := PeopleView{ config: d.config, docs: d.settings.cache }
	if !v.known(workspace) { return error(unavailable) }
	return v.stamp(workspace)!
}

@[noinit]
pub struct WorkspaceRemoval {
	held HeldWorkspace
pub:
	parent    string
	workspace string
}

// Staging captures an edge, never a grant. A commit reopens the
// directory, checks the current parent and resolves the caller anew.
pub fn (w HeldWorkspace) stage_removal(child string, ctx context.Context) !WorkspaceRemoval {
	v, _, _, _ := w.read_workspace(ctx)!
	q := WorkspaceIntent{ actor: w.actor, at: w.at, method: 'removeWorkspace', item: child }
	v.authorize_workspace(q)!
	return WorkspaceRemoval{w, q.at, q.item}
}

pub fn (r WorkspaceRemoval) commit(ctx context.Context) ! {
	if r.parent != r.held.at { return error(unavailable) }
	r.held.edit('removeWorkspace', json2.encode({
		'workspace': r.workspace
	}), ctx)!
}

// Neither hold stores a permission. A restored subtree can become
// visible on a previously issued handle without issuing a new token.
pub fn (w HeldWorkspace) present(ctx context.Context) bool {
	access := w.rights(ctx) or { return false }
	return access.present
}

@[noinit]
pub struct HeldBoard {
	parent HeldWorkspace
	thing  string
}

pub fn (w HeldWorkspace) hold_board(id string, ctx context.Context) !HeldBoard {
	view := HeldBoard{w, id}
	if !view.present(ctx) { return error(unavailable) }
	return view
}

pub fn (h HeldBoard) present(ctx context.Context) bool {
	v, r, _, _ := h.parent.read_workspace(ctx) or { return false }
	if v.row_kind(h.thing) != 'test.board' { return false }
	access := v.on_item(r.viewer, h.parent.at, h.thing) or { return false }
	return access.role != 'none'
}
