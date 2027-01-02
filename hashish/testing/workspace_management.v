module testing

import context
import hashish.internal.contracts
import hashish.internal.model { sorted_keys, str_field }
import hashish.internal.roomroles

// Each row describes the actions available at this workspace. A bare
// management row gives neither the item's name nor its content.
pub struct ManagedItem {
pub:
	thing  string
	hidden bool
	places bool
	let_in bool @[json: 'letIn']
}

pub struct WorkspaceRights {
pub:
	role    string
	present bool
	request bool
	move    bool
	rename  bool
	hide    bool
	share   bool
}

fn (w HeldWorkspace) read_workspace(ctx context.Context) !(PeopleView, WorkspaceReader, FactRead, &PeopleDirectory) {
	t := w.host.things_store(ctx)!
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	v := PeopleView{ locks: d.settings.locks, creators: d.registered_choices(), config: d.config, now: d.config.clock()!, docs: d.settings.cache, boards_absent: d.settings.boards_absent, extra_absent: d.settings.extra_absent, session_absent: d.settings.session_absent }
	r := v.workspace_reader(w.actor, w.at)!
	if !d.host.signed_action(w.actor, 'scopeAccess') { return error(unavailable) }
	return v, r, d.start_read(v), d
}

pub fn (w HeldWorkspace) rights(ctx context.Context) !WorkspaceRights {
	_, r, _, _ := w.read_workspace(ctx)!
	return WorkspaceRights{roomroles.ranks[r.rank], r.right(1), r.right(2), r.right(3), r.right(4), r.right(5), r.right(6)}
}

// The guard's requirement survives removal of its defining test plugin.
// Empty means the kind needs no additional rank at this workspace.
pub fn (w HeldWorkspace) place_needs(kind string, ctx context.Context) !string {
	_, r, _, _ := w.read_workspace(ctx)!
	if kind !in ['test.board', 'test.noted', 'test.guard', 'test.renamer', 'test.defaults'] {
		return error(unavailable)
	}
	if contracts.placement_action(true, true, kind == 'test.guard', r.rank) == 2 { return 'admin' }
	return ''
}

pub fn (w HeldWorkspace) managed_items(kind string, ctx context.Context) ![]ManagedItem {
	v, r, snapshot, origin := w.read_workspace(ctx)!
	mut mapped := []ManagedItem{}
	for key in sorted_keys(v.docs.keys()) {
		if !key.starts_with('thing/') { continue }
		id := key.all_after('/')
		name := v.row_kind(id)
		if kind != '' && kind != name { continue }
		home := v.item_home(id)
		visible := v.available_item(w.at, id)
		if !visible && (w.at == v.config.pi || !v.available_item(v.parent_of(w.at), id)) {
			continue
		}
		rank := if visible { roomroles.ranks.index(v.on_item(r.viewer, w.at, id)!.role) } else { 0 }
		places := contracts.placement_action(true, true, v.guarded_item(id), r.rank) == 3
		ticks, known := v.policy_ticks(name, rank, r.worker)
		if !known { continue }
		opens := ticks.len > 0
		doc := v.docs[key] or { continue }
		fixed := 'fixed' in doc.as_map()
		mode := contracts.placement_row(home == w.at, visible, opens, places, !fixed && r.right(3), r.right(5), r.right(6) && rank == 4)
		if mode != 0 { mapped << ManagedItem{id, !visible, places, mode == 2} }
	}
	// Do not release a list computed from superseded permissions.
	_, access, now, active := w.read_workspace(ctx)!
	if snapshot.serial != now.serial || snapshot.generation != now.generation || now.opened < snapshot.opened
		|| access.rank != r.rank || active != origin || access.viewer != r.viewer {
		return error(unavailable)
	}
	return mapped
}

// Remove or restore the board fixture's declarations. Existing items stay
// in Chord and retain their recorded placement policy while uninstalled.
pub fn (t TestThings) board_kinds(installed bool, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || !d.host.live() || !d.host.tree.intact() || thing_cancelled(ctx) {
		return error(unavailable)
	}
	mut settings := d.settings
	if settings.boards_absent != installed { return }
	now := if policy_locks_key in settings.cache { d.config.clock()! } else { i64(0) }
	settings.boards_absent = !installed
	settings.kind_versions['test.board']++
	settings.kind_versions['test.guard']++
	d.sweeps.signal()
	if 'test.board' in settings.make_catalog.kinds || 'test.guard' in settings.make_catalog.kinds {
		next := settings.make_catalog.generation + 1
		mut changed := settings.make_catalog.kinds.clone()
		for name in ['test.board', 'test.guard'] {
			if old := changed[name] {
				changed[name] = MakeEntry{ ...old, registration: next }
			}
		}
		settings.make_catalog = MakeCatalog{ ...settings.make_catalog, kinds: changed, generation: next }
	}
	d.refresh_locks(false, now)
	mut pulse := d.host.policies
	pulse.signal()
	settings.generation++
}

fn (v &PeopleView) guarded_item(id string) bool {
	if !v.boards_absent { return v.row_kind(id) == 'test.guard' }
	doc := v.docs['thing/' + id] or { return false }
	return str_field(doc.as_map(), 'placeAtLeast') == 'admin'
}
