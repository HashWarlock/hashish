module testing

import context
import hashish.internal.model { encode, field, str_field }
import hashish.internal.roomregistry
import json2

// A page's host supplies view identifiers, titles and policy limits, never
// the role, ancestor path, actor, current opener or item list.
pub struct PageWorkspacePolicy {
pub:
	views []string
	titles map[string]string
	has_views []string
	locked []string
	loading bool
	allowed []string = ['opensWith','inheritThings','move','archive','delete']
	requested []string = ['opensWith','inheritThings','move','archive','delete']
}

fn page_selected(raw json2.Any) string {
	if raw !is map[string]json2.Any { return '' }
	entry := raw.as_map()
	kind := str_field(entry, 'kind')
	return kind + ' ' + str_field(entry, kind)
}

// Resolve actions only over the signed management projection. An item
// with no readable ticks exposes its kind title, never a private name.
fn (v &PeopleView) page_row(list ItemListing, m ItemListRow,
	policy PageWorkspacePolicy, catalog CreationInput) !roomregistry.PageManagedRow {
	kind := m.kind
	meta := v.row('thing/' + m.thing)!
	mut source := ''
	if m.from != '' {
		for i, step in list.path {
			if step.workspace == m.from && step.present {
				source = if i == 0 { 'Global' } else { step.name }
			}
		}
	}
	return roomregistry.PageManagedRow{
		id: m.thing
		name: if m.let_in || (m.hidden && m.ticks.len > 0) { m.name } else { '' }
		kind: kind
		title: policy.titles[kind] or { kind }
		origin: m.from
		source: source
		single: v.single_kind(kind)
		hidden: m.hidden
		fixed: m.fixed
		kept: 'kept' in meta
		locked: m.thing in policy.locked
		admitted: m.let_in
		places: m.places
		share: m.shares
		views: m.available && kind in policy.has_views
		make: catalog.permits(kind, false)
	}
}

pub fn (w HeldWorkspace) workspace_page(subject roomregistry.PageSubject, policy PageWorkspacePolicy,
	ctx context.Context) !roomregistry.PageWorkspaceRead {
	w.page_invites(ctx)!.check(subject)!
	if subject.target.kind != 'workspace' { return error(unavailable) }
	v, r, before, origin := w.read_workspace(ctx)!
	line := v.line_info(w.at, true).as_map()
	path := v.walk(w.at)!
	parent := if path.len > 1 { path[1].at } else { '' }
	mut parent_move := false
	if parent != '' {
		if p := v.workspace_reader(w.actor, parent) { parent_move = p.right(3) }
	}
	catalog := v.creation_input(w.at, r)
	scope := v.item_scope(ItemQuery{ at: w.at, filter: ItemFilter{ management: true } }, r.viewer, r.worker)!
	mut entries := map[string]OrderedItem{}
	for key, _ in v.docs {
		if !key.starts_with('thing/') { continue }
		item := v.list_item(scope, key.all_after('/'))!
		if item.placement != 0 { entries[item.row.thing] = item }
	}
	list := scope.snapshot(entries)
	mut rows := []roomregistry.PageManagedRow{cap: list.rows.len}
	for item in list.rows {
		rows << v.page_row(list, item, policy, catalog)!
	}
	answer := roomregistry.PageWorkspaceRead{
		present: true
		name: str_field(line, 'name')
		parent: parent
		person: w.actor.kind == 'person'
		owner: v.owner_flag(w.actor.id)
		parent_move: parent_move
		rename: r.right(4)
		move: r.right(3)
		hide: r.right(5)
		make: make_options.any(catalog.permits(it, workspace_maker(it)))
		inherit: field(line, 'showsThings') == json2.Any(true)
		locks_ready: !policy.loading
		allowed: policy.allowed.clone()
		requested: policy.requested.clone()
		views: policy.views.clone()
		selected: page_selected(v.opens_with(w.at))
		rows: rows
	}
	_, after, now, active := w.read_workspace(ctx)!
	if active != origin || now.serial != before.serial || now.generation != before.generation
		|| now.opened < before.opened || after.rank != r.rank || after.viewer != r.viewer {
		return error(unavailable)
	}
	return answer
}

// A parent call is bound to the original person and session. The
// directory checks the exact edge and authorization under its write lock.
pub fn (w HeldWorkspace) workspace_write(change roomregistry.PageWorkspaceChange,
	signal roomregistry.PageSheetSignal, ctx context.Context) ! {
	w.page_invites(ctx)!.check(change.subject)!
	if signal.aborted() || change.subject.target.kind != 'workspace' { return error(unavailable) }
	mut parent := ctx
	request, cancel := context.with_cancel(mut parent)
	defer { cancel() }
	signal.on_abort(cancel)!
	e := change.edit
	match e.action {
		'rename' { w.edit('setName', encode({ 'name': json2.Any(e.value) }), request)! }
		'inherit' { w.edit('setShowsThings', encode({ 'shown': json2.Any(e.shown) }), request)! }
		'hide','enable' {
			w.edit('hideThing', encode({
				'thing': json2.Any(e.id)
				'shown': json2.Any(e.action == 'enable')
			}), request)!
		}
		'opener' {
			if e.value == '' { return w.set_opening('null', request) }
			kind, id := e.value.split_once(' ') or { return error(unavailable) }
			if kind !in ['view','app'] || !app_identifier(id) { return error(unavailable) }
			w.set_opening(encode({ 'kind': json2.Any(kind), kind: json2.Any(id) }), request)!
		}
		'archive','delete' {
			if change.parent == '' || change.parent == w.at { return error(unavailable) }
			above := HeldWorkspace{w.host, w.actor, change.parent}
			mut args := { 'workspace': json2.Any(w.at) }
			if e.action == 'archive' {
				args['archived'] = true
				above.edit('archiveWorkspace', encode(args), request)!
			} else {
				above.edit('removeWorkspace', encode(args), request)!
			}
		}
		else { return error(unavailable) }
	}
}
