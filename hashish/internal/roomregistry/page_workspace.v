module roomregistry

import hashish.internal.contracts

const place_offers = ['opensWith', 'inheritThings', 'move', 'archive', 'delete']

pub struct PageWorkspaceRead {
pub:
	present     bool
	name        string
	parent      string
	person      bool
	owner       bool
	parent_move bool
	rename      bool
	move        bool
	hide        bool
	make        bool
	inherit     bool
	locks_ready bool
	allowed     []string = place_offers
	requested   []string = place_offers
	views       []string
	selected    string
	rows        []PageManagedRow
}

pub struct PageWorkspaceMenu {
pub:
	owner    bool
	opener   bool
	edit     bool
	move     bool
	archive  bool
	delete   bool
	inherit  bool
	rename   bool
	create   bool
}

pub struct PageWorkspaceView {
pub:
	name      string
	menu      PageWorkspaceMenu
	choices   []string
	selected  string
	inherited bool
	list      PageRowList
	selected_row string
	default_app string
}

pub type PageWorkspaceReader = fn (PageSubject) !PageWorkspaceRead

@[noinit]
pub struct PageWorkspace {
	sheets PageSheets
	read   PageWorkspaceReader @[required]
	config PageListOptions
}

// The host supplies only current, authorized page data. The document
// supplies the target, workspace path, application set and Share right.
pub fn (cmd PageCommands) workspace(config PageListOptions, read PageWorkspaceReader) !PageWorkspace {
	if cmd.subject.target.kind != 'workspace' || config.omit.len > 512 { return error(refused) }
	sheets := cmd.sheets(fn (_ PageSubject) PageSettingsAccess { return PageSettingsAccess{} })!
	return PageWorkspace{sheets, read, PageListOptions{ ...config, omit: config.omit.clone() }}
}

pub fn (apps PageApps) opening_choices(thing bool, views []string, selected string) ![]string {
	if views.len > 512 || apps.entries.len > 512 { return error(refused) }
	mut choices := []string{}
	if contracts.place_choice(thing, views.len, false, false, false) {
		for view in views {
			key := 'view ' + view
			if !view_name(view) || key in choices { return error(refused) }
			choices << key
		}
	}
	if !apps.loading {
		for app in apps.entries {
			key := 'app ' + app.id
			if contracts.place_choice(thing, views.len, true, app.listed, key == selected) {
				if !view_name(app.id) || key in choices { return error(refused) }
				choices << key
			}
		}
	}
	return choices
}

fn (a PageWorkspaceRead) offers(action string, enabled bool) bool {
	return contracts.place_manage(a.present, action in a.allowed, action in a.requested, enabled)
}

fn (a PageWorkspaceRead) menu(share bool, choices bool) PageWorkspaceMenu {
	child := a.parent != ''
	change := contracts.place_parent_action(child, a.parent_move, false, share)
	edit := a.offers('opensWith', choices)
	return PageWorkspaceMenu{
		owner:   contracts.place_owner(a.present, !child, a.person, a.owner)
		rename:  a.present && a.rename
		create:  a.present && a.make
		opener:  edit
		edit:    edit && a.rename
		move:    a.offers('move', contracts.place_parent_action(child, a.parent_move, true, share))
		archive: a.offers('archive', change)
		delete:  a.offers('delete', change)
		inherit: a.offers('inheritThings', child && a.hide)
	}
}

struct PlaceSnapshot {
	access PageWorkspaceRead
	menu PageWorkspaceMenu
	choices []string
	default_app string
}

fn (p PageWorkspace) snapshot() !PlaceSnapshot {
	cmd := p.sheets.cmd
	if !cmd.state.live() { return error(refused) }
	a := p.read(cmd.subject)!
	f := cmd.facts()!
	path := f.path
	if !a.present || path.len == 0 || path.last().workspace != cmd.subject.target.workspace
		|| (a.parent == '') != (path.len == 1) || (a.parent != '' && path[path.len - 2].workspace != a.parent)
		|| !sheet_name(a.name) || a.allowed.len > 16 || a.requested.len > 16 {
		return error(refused)
	}
	choices := f.apps.opening_choices(false, a.views, a.selected)!
	// Default is the ancestor selection with this workspace's choice cleared.
	above := f.apps.pick(PageFace{}, path[..path.len - 1])!
	return PlaceSnapshot{a, a.menu(f.grant.share, choices.len > 0), choices, above.id}
}

// Folds and selection are local to this mounted document. A removed or
// inaccessible row cannot reopen a sheet if its ID is later reused.
pub fn (p PageWorkspace) view() !PageWorkspaceView {
	snap := p.snapshot()!
	a := snap.access
	mut s := p.sheets.cmd.state
	s.gate.lock()
	expanded := s.unfolded.clone()
	s.gate.unlock()
	list := a.listing(p.config, expanded)!
	// Collation may cross a frame or grant change. Check the lease again
	// before releasing any labels. Do not return a stale Move offer.
	check := p.sheets.cmd.facts()!
	if a.menu(check.grant.share, snap.choices.len > 0) != snap.menu { return error(refused) }
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed { return error(refused) }
	if s.row_id != '' && !list.groups.any(it.rows.any(it.id == s.row_id && it.more)) {
		s.row_id = ''
	}
	return PageWorkspaceView{
		name: a.name
		menu: snap.menu
		choices: if snap.menu.opener { snap.choices } else { []string{} }
		selected: if snap.menu.opener && a.selected in snap.choices { a.selected } else { '' }
		inherited: a.inherit
		list: list
		selected_row: s.row_id
		default_app: if snap.menu.opener { snap.default_app } else { '' }
	}
}

pub fn (p PageWorkspace) fold(key string) ! {
	view := p.view()!
	if !view.list.groups.any(it.key == key && it.count > 1) { return error(refused) }
	mut s := p.sheets.cmd.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || s.layers.len != 0 || s.row_id != '' { return error(refused) }
	idx := s.unfolded.index(key)
	if idx >= 0 {
		s.unfolded.delete(idx)
	} else {
		if s.unfolded.len >= 16384 { return error(refused) }
		s.unfolded << key
	}
}

fn (view PageWorkspaceView) row(id string) !PageListedRow {
	for group in view.list.groups {
		for row in group.rows {
			if row.id == id { return row }
		}
	}
	return error(refused)
}

pub fn (p PageWorkspace) select_row(id string) ! {
	if id != '' && !p.view()!.row(id)!.more { return error(refused) }
	mut s := p.sheets.cmd.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || s.layers.len > 0 { return error(refused) }
	s.row_id = id
}

pub fn (p PageWorkspace) open_row(id string) !PageMove {
	view := p.view()!
	row := view.row(id)!
	if view.selected_row != '' || (p.config.direct && !row.actions.open) { return error(refused) }
	cmd := p.sheets.cmd
	s := cmd.state
	s.gate.lock()
	busy := s.closed || s.layers.len > 0
	s.gate.unlock()
	if busy { return error(refused) }
	target := PageTarget{'thing', cmd.subject.target.workspace, id}
	to := PageDestination{ kind: if p.config.direct { 'auto' } else { 'settings' } }
	return cmd.links.move(target, to, PageOptions{})
}
