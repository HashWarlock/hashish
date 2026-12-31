module roomregistry

import hashish.internal.contracts
import unicode
import sync
import time

@[heap]
struct SheetSignalData {
	gate &sync.Mutex = sync.new_mutex()
mut:
	cancelled bool
	notify    ?fn ()
}

@[noinit]
pub struct PageSheetSignal {
	data &SheetSignalData
}

pub fn (signal PageSheetSignal) aborted() bool {
	data := signal.data
	data.gate.lock()
	defer { data.gate.unlock() }
	return data.cancelled
}

// Bind the service request's cancellation function. Back before binding
// is still delivered. An answered call is never retroactively cancelled.
pub fn (signal PageSheetSignal) on_abort(stop fn ()) ! {
	mut data := signal.data
	data.gate.lock()
	if data.notify != none {
		data.gate.unlock()
		return error(refused)
	}
	data.notify = stop
	early := data.cancelled
	data.gate.unlock()
	if early { stop() }
}

fn (signal PageSheetSignal) abort() {
	mut data := signal.data
	data.gate.lock()
	notify := data.notify
	first := !data.cancelled
	data.cancelled = true
	data.gate.unlock()
	if first {
		if stop := notify { stop() }
	}
}

// A completed removal may already have removed the displayed item from
// Locate. Verify the document, source lease and parent independently.
// Never revive the removed item just to navigate away from it.
fn (cmd PageCommands) after_removal(workspace string, destination string) !PageMove {
	mut doc := cmd.links.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	if !cmd.state.live() || doc.previous.frame != cmd.links.frame { return error(refused) }
	parent := PageTarget{ kind: 'workspace', workspace: workspace }
	grant := cmd.reader(PageSubject{ ...cmd.subject, target: parent })
	read := doc.read(parent)
	cmd.links.base(lease)!
	now := time.now().unix_milli()
	if !contracts.target_command_live(grant.visible, cmd.state.live() && now < cmd.until && read.visible(parent),
		cmd.version, grant.generation, grant.expires_ms, now) {
		return error(refused)
	}
	to := PageDestination{ kind: destination }
	return PageMove{ kind: 'push', path: to.arrival(parent, cmd.links.drawing())!.address()! }
}

struct PendingSheet {
	change PageSheetChange
	signal PageSheetSignal
	ending string
}

// Match String.trim in the title and name fields, including U+FEFF.
fn title_space(point rune) bool {
	return point == 0xfeff || (point != 0x85 && unicode.is_space(point))
}

fn trimmed_title(text string) string {
	points := text.runes()
	mut start := 0
	mut end := points.len
	for start < end && title_space(points[start]) { start++ }
	for end > start && title_space(points[end - 1]) { end-- }
	return points[start..end].string()
}

fn (sheet PageSheet) prepare(edit bool) !PendingSheet {
	host := sheet.host
	cmd := host.cmd
	menu := host.settings()!
	mut s := cmd.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.top(sheet.id) { return error(refused) }
	mut row := &s.layers[s.layers.len - 1]
	kind := row.options.kind
	pending := row.running != none
	can := if edit {
		kind == 'row' && row.editing && menu.rename
	} else {
		kind in ['popover', 'confirm'] || (kind == 'delete' && menu.delete)
	}
	if !contracts.sheet_start(true, can, pending) { return error(refused) }
	signal := PageSheetSignal{&SheetSignalData{}}
	name := trimmed_title(row.draft)
	change := PageSheetChange{cmd.subject, if edit {
		'rename'
	} else if kind == 'delete' {
		'delete'
	} else {
		'confirm'
	}, name}
	if edit {
		mode := contracts.sheet_save(row.editing, can, pending, sheet_name(row.draft), name == '', name == row.name)
		if mode == 0 { return error(refused) }
		if mode == 1 {
			only := row.options.rename_only
			row.editing = false
			row.failed = false
			row.draft = ''
			if only { s.layers.delete_last() }
			return PendingSheet{change, signal, if only { 'closed' } else { 'unchanged' }}
		}
	}
	row.running = signal
	row.failed = false
	return PendingSheet{change, signal, ''}
}

fn (sheet PageSheet) answer(p PendingSheet, ok bool) PageSheetResult {
	cmd := sheet.host.cmd
	deleting := p.change.action == 'delete'
	editing := p.change.action == 'rename'
	mut move := PageMove{}
	mut allowed := sheet.active() && !p.signal.aborted()
	if allowed && ok && deleting {
		move = cmd.after_removal(cmd.subject.target.workspace, 'settings') or {
			allowed = false
			PageMove{}
		}
	} else if allowed {
		menu := sheet.host.settings() or {
			allowed = false
			PageSettingsMenu{}
		}
		allowed = allowed && (!editing || menu.rename) && (!deleting || menu.delete)
	}
	mut s := cmd.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.top(sheet.id) { return PageSheetResult{ step: 'dropped' } }
	mut row := &s.layers[s.layers.len - 1]
	mode := contracts.sheet_reply(row.running != none, allowed, p.signal.aborted(), ok, editing, row.options.rename_only, deleting)
	row.running = none
	if mode == 1 {
		row.failed = true
		return PageSheetResult{ step: 'retry' }
	}
	if mode == 3 {
		row.editing = false
		row.draft = ''
		row.name = p.change.name
		return PageSheetResult{ step: 'saved' }
	}
	s.layers.delete_last()
	if mode == 4 { return PageSheetResult{ step: 'navigate', move: move } }
	return PageSheetResult{ step: if mode == 0 { 'dropped' } else { 'closed' } }
}

fn (sheet PageSheet) perform(edit bool, write SheetWriter) !PageSheetResult {
	p := sheet.prepare(edit)!
	if p.ending != '' { return PageSheetResult{ step: p.ending } }
	if p.signal.aborted() { return PageSheetResult{ step: 'dropped' } }
	write(p.change, p.signal) or { return sheet.answer(p, false) }
	return sheet.answer(p, true)
}

// Enter requests blur in the browser. Blur is the sole save path.
pub fn (sheet PageSheet) blur(write SheetWriter) !PageSheetResult {
	return sheet.perform(true, write)
}

pub fn (sheet PageSheet) confirm(write SheetWriter) !PageSheetResult {
	return sheet.perform(false, write)
}
