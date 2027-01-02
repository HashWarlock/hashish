module roomregistry

// Pi's modal command scopes, PickerShell, RowSheet and ConfirmPopover
// (MIT, docs/vroom/PI-LICENSE). One stack per mounted document. No
// callback runs while the command mutex is held.
import encoding.utf16
import encoding.utf8
import hashish.internal.contracts

pub struct PageSettingsAccess {
pub:
	here           bool
	fixed          bool
	kept           bool
	places         bool
	admitted       bool
	move           bool
	rename         bool
	own_title      bool
	face_move      bool
	face_delete    bool
	request_move   bool
	request_delete bool
	request_opener bool
	has_choices    bool
}

pub struct PageSettingsMenu {
pub:
	rename bool
	move   bool
	delete bool
	opener bool
}

pub type PageSettingsReader = fn (PageSubject) PageSettingsAccess

pub struct PageSheetOptions {
pub:
	kind        string = 'sheet' // sheet, row, picker, confirm, popover or delete
	phone       bool
	name        string
	rename_only bool
}

pub struct PageSheetView {
pub:
	form    string
	editing bool
	draft   string
	pending bool
	failed  bool
}

pub struct PageSheetResult {
pub:
	step string // ignored, cancelled, retry, saved, closed, aborted, dropped or navigate
	move PageMove
}

pub struct PageSheetChange {
pub:
	subject PageSubject
	action  string
	name    string
}

pub type SheetWriter = fn (PageSheetChange, PageSheetSignal) !

@[noinit]
pub struct PageSheets {
	cmd    PageCommands
	reader PageSettingsReader @[required]
}

@[noinit]
pub struct PageSheet {
	host PageSheets
	id   int
}

struct SheetLayer {
	id      int
	options PageSheetOptions
mut:
	form    int
	name    string
	editing bool
	draft   string
	failed  bool
	running ?PageSheetSignal
	release ?fn ()
}

fn (mut s CommandState) retire() {
	s.gate.lock()
	s.closed = true
	ended := s.layers.clone()
	s.layers.clear()
	s.unfolded.clear()
	s.row_id = ''
	s.writes.clear()
	s.gate.unlock()
	for layer in ended {
		if stop := layer.running { stop.abort() }
		if release := layer.release { release() }
	}
}

fn (mut doc Document) retire_sheets() {
	if mut old := doc.panels {
		old.retire()
		doc.panels = none
	}
}

// The trusted host binds the Settings reader once for the whole stack.
// Rebinding requires a fresh command scope and retires its predecessor.
pub fn (cmd PageCommands) sheets(reader PageSettingsReader) !PageSheets {
	cmd.facts()!
	mut doc := cmd.links.doc
	doc.enter()!
	defer { doc.leave() }
	cmd.links.base(doc.begin()!)!
	mut s := cmd.state
	s.gate.lock()
	if s.closed || s.bound {
		s.gate.unlock()
		return error(refused)
	}
	s.bound = true
	s.gate.unlock()
	doc.retire_sheets()
	doc.panels = s
	return PageSheets{cmd, reader}
}

fn settings_menu(a PageSettingsAccess, share bool) PageSettingsMenu {
	can_move := contracts.settings_change(a.here, a.fixed, a.kept, a.places, a.move, a.face_move, a.request_move)
	return PageSettingsMenu{
		rename: contracts.settings_rename(a.here, a.fixed, a.admitted, a.rename, a.own_title)
		move:   contracts.settings_move(can_move, a.admitted, share)
		delete: contracts.settings_change(a.here, a.fixed, a.kept, a.places, a.move, a.face_delete, a.request_delete)
		opener: contracts.settings_opener(a.here, a.fixed, a.admitted, a.request_opener, a.has_choices)
	}
}

pub fn (host PageSheets) settings() !PageSettingsMenu {
	cmd := host.cmd
	if !cmd.state.live() { return error(refused) }
	access := host.reader(cmd.subject)
	f := cmd.facts()!
	return settings_menu(access, f.grant.share)
}

fn sheet_name(text string) bool {
	return text.len <= 800 && utf8.validate_str(text) && !text.contains('\x00') && utf16.encode(text).len <= 200
}

fn (s &CommandState) top(id int) bool {
	last := if s.layers.len == 0 { 0 } else { s.layers.last().id }
	return contracts.sheet_dispatch(!s.closed, id, last)
}

pub fn (host PageSheets) show(o PageSheetOptions) !PageSheet {
	return host.push_sheet(o, false)
}

fn (host PageSheets) push_sheet(o PageSheetOptions, exclusive bool) !PageSheet {
	if o.kind !in ['sheet', 'row', 'confirm', 'popover', 'picker', 'delete']
		|| (o.rename_only && o.kind != 'row') || !sheet_name(o.name) {
		return error(refused)
	}
	menu := host.settings()!
	if (o.rename_only && !menu.rename) || (o.kind == 'delete' && (!menu.delete || host.cmd.subject.target.kind != 'thing')) {
		return error(refused)
	}
	mut s := host.cmd.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || s.layers.len >= 32 || s.last_id >= 2147483647 { return error(refused) }
	if exclusive && (s.layers.len != 0 || s.row_id != '' || s.writes.len != 0) {
		return error(refused)
	}
	if s.layers.len > 0 && (s.layers.last().running != none || s.layers.last().release != none) {
		return error(refused)
	}
	s.last_id++
	s.layers << SheetLayer{
		id:      s.last_id
		options: o
		name:    o.name
		form:    contracts.sheet_form(o.kind == 'picker', o.kind == 'popover', o.phone, 0)
		editing: o.rename_only
		draft:   if o.rename_only { o.name } else { '' }
	}
	return PageSheet{host, s.last_id}
}

// Commands from outside a sheet also begin at the topmost overlay.
pub fn (sheet PageSheet) active() bool {
	s := sheet.host.cmd.state
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.top(sheet.id)
}

pub fn (sheet PageSheet) view() !PageSheetView {
	menu := sheet.host.settings()!
	mut s := sheet.host.cmd.state
	s.gate.lock()
	if !s.top(sheet.id) {
		s.gate.unlock()
		return error(refused)
	}
	row := s.layers.last()
	if (row.editing && !menu.rename) || (row.options.kind == 'delete' && !menu.delete) {
		s.layers.delete_last()
		s.gate.unlock()
		if cancel := row.running { cancel.abort() }
		return error(refused)
	}
	s.gate.unlock()
	return PageSheetView{['', 'modal', 'drawer', 'popover'][row.form], row.editing, row.draft, row.running != none, row.failed}
}

pub fn (sheet PageSheet) resize(phone bool) !bool {
	sheet.view()!
	mut s := sheet.host.cmd.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.top(sheet.id) { return error(refused) }
	mut item := &s.layers[s.layers.len - 1]
	item.form = contracts.sheet_form(item.options.kind == 'picker', item.options.kind == 'popover', phone, item.form)
	if item.form != 0 { return true }
	s.layers.delete_last()
	return false
}

pub fn (sheet PageSheet) dismiss(reason string) !PageSheetResult {
	event := ['', 'escape', 'cancel', 'outside', 'back'].index(reason)
	if event < 1 { return error(refused) }
	mut s := sheet.host.cmd.state
	s.gate.lock()
	if !s.top(sheet.id) {
		s.gate.unlock()
		return PageSheetResult{ step: 'ignored' }
	}
	mut item := &s.layers[s.layers.len - 1]
	stop := item.running
	cleanup := item.release
	mode := contracts.sheet_dismiss(event, true, item.editing, item.options.rename_only, stop != none)
	if mode == 1 {
		item.editing = false
		item.draft = ''
		item.failed = false
	}
	if mode >= 2 { s.layers.delete_last() }
	s.gate.unlock()
	if mode == 3 {
		if cancel := stop { cancel.abort() }
	}
	if mode >= 2 {
		if release := cleanup { release() }
	}
	return PageSheetResult{ step: ['ignored', 'cancelled', 'closed', 'aborted'][mode] }
}

pub fn (host PageSheets) return_focus(attached bool, disabled bool, elsewhere bool) bool {
	host.cmd.facts() or { return false }
	return contracts.sheet_return_focus(attached, disabled, elsewhere)
}

pub fn (sheet PageSheet) rename() ! {
	if !sheet.host.settings()!.rename { return error(refused) }
	mut s := sheet.host.cmd.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.top(sheet.id) { return error(refused) }
	mut row := &s.layers[s.layers.len - 1]
	if row.options.kind != 'row' || row.editing || row.running != none { return error(refused) }
	row.editing = true
	row.draft = row.name
	row.failed = false
}

pub fn (sheet PageSheet) type_name(draft string) ! {
	if !sheet_name(draft) || !sheet.host.settings()!.rename { return error(refused) }
	mut s := sheet.host.cmd.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.top(sheet.id) { return error(refused) }
	mut row := &s.layers[s.layers.len - 1]
	if !row.editing || row.running != none { return error(refused) }
	row.draft = draft
	row.failed = false
}
