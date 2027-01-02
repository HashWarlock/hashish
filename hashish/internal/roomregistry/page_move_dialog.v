module roomregistry

// Pi Things MoveDialog, useMoveRead and MoveOptions (MIT, docs/vroom/PI-LICENSE).
// Source identity comes from the mounted command scope. A picker supplies
// only the ID of a row in the latest authorized level.
import hashish.internal.contracts
import hashish.internal.nativeicu

pub struct PageMoveRequest {
pub:
	subject PageSubject
	from    string
	kind    string
	to      string
}

pub struct PageMoveChild {
pub:
	id      string
	kind    string
	name    string
	leaf    bool
	present bool
}

pub struct PageMoveLevel {
pub:
	id       string
	parent   string
	kind     string
	name     string
	move     bool
	children []PageMoveChild
}

pub struct PageMoveChoice {
pub:
	label string
	count int
	item  string // empty where the reader may not see the name
}

pub struct PageMoveImpact {
pub:
	items             []string
	people            []string
	unseen_items      int
	unseen_people     int
	group_uses        int
	choices           []PageMoveChoice
	archived_left_out bool
}

pub fn (i PageMoveImpact) empty() bool {
	return contracts.move_empty(i.items.len, i.unseen_items, i.people.len, i.unseen_people,
		i.group_uses, 0, i.choices.len)
}

fn (i PageMoveImpact) copy() PageMoveImpact {
	return PageMoveImpact{ ...i, items: i.items.clone(), people: i.people.clone(), choices: i.choices.clone() }
}

pub struct PageMoveRead {
pub:
	state  string // loading, ready, unavailable or failed
	needs  string // a required destination role for a thing
	impact PageMoveImpact
	// A new registry revision renews the offers and their defaults.
	registry i64
}

pub struct PageMoveOffer {
pub:
	key        string
	label      string
	by_default bool
	run        ?fn (PageMoveRequest, PageSheetSignal) !
}

pub struct PageMoveOption {
pub:
	kinds []string
	offer fn (PageMoveRequest, PageSheetSignal) !PageMoveOffer @[required]
}

pub struct PageMoveEvents {
pub:
	changed fn () bool = fn () bool { return false }
	close   fn ()      = fn () {}
}

pub struct PageMoveDriver {
pub:
	kind    string
	level   fn (PageMoveRequest, string) !PageMoveLevel         @[required]
	read    fn (PageMoveRequest, PageSheetSignal) !PageMoveRead @[required]
	write   fn (PageMoveRequest, PageSheetSignal) !             @[required]
	watch   ?fn (PageMoveRequest) !PageMoveEvents
	options []PageMoveOption
}

pub struct PageMoveRow {
pub:
	action   string // up, here, enter or pick
	id       string
	kind     string
	name     string
	disabled bool
	current  bool
}

pub struct PageMoveCheck {
pub:
	key     string
	label   string
	checked bool
}

pub struct PageMoveView {
pub:
	form          string
	level         string
	to            string
	state         string // choose, loading, ready, unavailable, failed, retry, pending or partial
	rows          []PageMoveRow
	needs         string
	impact        PageMoveImpact
	options       []PageMoveCheck
	confirm       bool
	failed_option string
}

pub struct PageMoveOutcome {
pub:
	step          string // dropped, review, retry, partial or moved
	to            string
	failed_option string
}

@[heap]
struct MovePanel {
	events PageMoveEvents
mut:
	level     string
	to        string
	id        int
	reading   ?PageSheetSignal
	registry  i64
	offered   bool
	offers    []PageMoveOffer
	checks    []PageMoveCheck
	reviewed  ?PageMoveRead
	committed bool
	failed    string
}

@[noinit]
pub struct PageMoveDialog {
	sheet     PageSheet
	workspace ?PageWorkspace
	source    PageMoveRequest
	driver    PageMoveDriver
	panel     &MovePanel
}

pub fn (workspace PageWorkspace) move_dialog(phone bool, driver PageMoveDriver) !PageMoveDialog {
	snap := workspace.snapshot()!
	if !snap.menu.move { return error(refused) }
	return workspace.sheets.begin_move(phone, driver, snap.access.parent, workspace)
}

pub fn (host PageSheets) move_dialog(phone bool, driver PageMoveDriver) !PageMoveDialog {
	target := host.cmd.subject.target
	if target.kind != 'thing' || !host.settings()!.move { return error(refused) }
	return host.begin_move(phone, driver, target.workspace, none)
}

fn (host PageSheets) begin_move(phone bool, driver PageMoveDriver, from string, workspace ?PageWorkspace) !PageMoveDialog {
	if !place_identifier(from) || !place_identifier(driver.kind) || driver.options.len > 256 {
		return error(refused)
	}
	mut opts := []PageMoveOption{}
	for option in driver.options {
		if option.kinds.len > 256 || !option.kinds.all(place_identifier(it)) {
			return error(refused)
		}
		opts << PageMoveOption{ ...option, kinds: option.kinds.clone() }
	}
	source := PageMoveRequest{host.cmd.subject, from, driver.kind, ''}
	sheet := host.push_sheet(PageSheetOptions{ phone: phone }, true)!
	mut events := PageMoveEvents{}
	if bind := driver.watch {
		events = bind(source) or {
			sheet.dismiss('back') or {}
			return error(refused)
		}
	}
	mut panel := &MovePanel{ events: events, level: from }
	mut s := host.cmd.state
	s.gate.lock()
	if !s.top(sheet.id) {
		s.gate.unlock()
		events.close()
		return error(refused)
	}
	// Dismissal, command replacement and document retirement have the
	// same release path. Never call a reader under the command mutex.
	s.layers[s.layers.len - 1].release = fn [s, panel] () {
		s.gate.lock()
		reading := panel.reading
		s.gate.unlock()
		if signal := reading { signal.abort() }
		panel.events.close()
	}
	s.gate.unlock()
	return PageMoveDialog{sheet, workspace, source, PageMoveDriver{ ...driver, options: opts }, panel}
}

fn (d PageMoveDialog) permitted() bool {
	if !d.sheet.active() { return false }
	if page := d.workspace {
		snap := page.snapshot() or { return false }
		return snap.menu.move && snap.access.parent == d.source.from
	}
	menu := d.sheet.host.settings() or { return false }
	return menu.move
}

pub fn (d PageMoveDialog) dismiss(reason string) !PageSheetResult {
	return d.sheet.dismiss(reason)
}

pub fn (d PageMoveDialog) resize(phone bool) !bool {
	return d.sheet.resize(phone)
}

pub fn (d PageMoveDialog) changed() bool {
	s := d.sheet.host.cmd.state
	s.gate.lock()
	poll := s.top(d.sheet.id) && d.panel.reading == none && s.layers.last().running == none && !d.panel.committed
	s.gate.unlock()
	return poll && d.panel.events.changed()
}

fn move_rows(level PageMoveLevel, target PageTarget, from string, chosen string, blocked bool, frozen bool) ![]PageMoveRow {
	workspace := target.kind == 'workspace'
	if !place_identifier(level.id) || !place_identifier(level.kind) || !sheet_name(level.name)
		|| level.children.len > 16384 || level.parent == level.id
		|| (level.parent != '' && !place_identifier(level.parent)) || (workspace && target.workspace == level.id) {
		return error(refused)
	}
	mut rows := []PageMoveRow{}
	if level.parent != '' {
		rows << PageMoveRow{'up', level.parent, '', '', frozen || (workspace && level.parent == target.workspace), false}
	}
	here := contracts.dialog_here(workspace, level.move, level.id == from, level.id == target.workspace, frozen)
	rows << PageMoveRow{'here', level.id, level.kind, level.name, !here, chosen == level.id}
	mut sorted := []ListedMember{}
	mut by_id := map[string]PageMoveRow{}
	mut seen := {
		level.id: true
	}
	if level.parent != '' { seen[level.parent] = true }
	for row in level.children {
		if !place_identifier(row.id) || row.id in seen || !place_identifier(row.kind) || !sheet_name(row.name) {
			return error(refused)
		}
		seen[row.id] = true
		mode := contracts.dialog_row(workspace, row.leaf, row.id == target.workspace, row.present,
			blocked && chosen == row.id, row.id == from, frozen)
		if mode == 0 { continue }
		container := !row.leaf && (!workspace || row.id != target.workspace)
		by_id[row.id] = PageMoveRow{if container { 'enter' } else { 'pick' }, row.id, row.kind, row.name, mode == 1, chosen == row.id}
		sorted << ListedMember{nativeicu.folded_name(row.name)!, PageListedRow{ id: row.id }}
	}
	for child in list_order(sorted) { rows << by_id[child.id] }
	return rows
}
