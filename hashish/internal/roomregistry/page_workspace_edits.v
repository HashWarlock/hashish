module roomregistry

import hashish.internal.contracts

pub struct PageWorkspaceEdit {
pub:
	action string // rename, opener, inherit, hide, enable or archive
	id     string
	value  string
	shown  bool
}

@[noinit]
pub struct PageWorkspaceChange {
pub:
	subject PageSubject
	parent  string
	edit    PageWorkspaceEdit
}

pub type PageWorkspaceWriter = fn (PageWorkspaceChange, PageSheetSignal) !

fn (p PageWorkspace) permits(snap PlaceSnapshot, e PageWorkspaceEdit) !bool {
	a := snap.access
	menu := snap.menu
	if e.action !in ['hide', 'enable'] && e.id != '' { return false }
	if e.action !in ['rename', 'opener'] && e.value != '' { return false }
	if e.action != 'inherit' && e.shown { return false }
	match e.action {
		'rename' { return menu.rename && sheet_name(e.value) && e.value != '' && e.value != a.name }
		'archive' { return menu.archive }
		'opener' { return menu.edit && (e.value == '' || e.value in snap.choices) }
		'inherit' { return menu.inherit && e.shown != a.inherit }
		'hide', 'enable' {
			modes := a.modes(p.config)!
			for i, row in a.rows {
				if row.id != e.id { continue }
				if e.action == 'enable' { return modes[i] == 3 && a.hide && row.places }
				return modes[i] == 1 && row.actions(a, false).hide
			}
			return false
		}
		else { return false }
	}
}

fn (mut s CommandState) start_edit(e PageWorkspaceEdit, eligible bool) !int {
	s.gate.lock()
	defer { s.gate.unlock() }
	top := s.layers.len == 0 && if e.action == 'hide' { s.row_id == e.id } else { s.row_id == '' }
	busy := e.action in s.writes || 'archive' in s.writes || (e.action == 'archive' && s.writes.len != 0)
	if s.turn == 2147483647 || !contracts.place_start(!s.closed, top, eligible, busy, e.action == 'opener' && 'archive' !in s.writes) {
		return error(refused)
	}
	s.turn++
	s.writes[e.action] = s.turn
	return s.turn
}

fn (mut s CommandState) end_edit(e PageWorkspaceEdit, turn int, live bool, ok bool) PageSheetResult {
	s.gate.lock()
	defer { s.gate.unlock() }
	current := s.writes[e.action] == turn
	if current { s.writes.delete(e.action) }
	same := e.action != 'hide' || e.id == s.row_id
	mode := contracts.place_finish(current && same, live && !s.closed, false, ok, false, false)
	if mode == 2 && e.action == 'hide' { s.row_id = '' }
	return PageSheetResult{ step: ['dropped','retry','saved'][mode] }
}

// The writer owns its authenticated hold until its call settles. A page
// change retires the reply, not an archive already submitted to the parent.
// Only the most recent opener change can publish a result.
pub fn (p PageWorkspace) apply(edit PageWorkspaceEdit, write PageWorkspaceWriter) !PageSheetResult {
	cmd := p.sheets.cmd
	snap := p.snapshot()!
	if edit.action == 'rename' && !sheet_name(edit.value) { return error(refused) }
	e := if edit.action == 'rename' {
		PageWorkspaceEdit{ ...edit, value: trimmed_title(edit.value) }
	} else { edit }
	mut s := cmd.state
	turn := s.start_edit(e, p.permits(snap, e)!)!
	change := PageWorkspaceChange{cmd.subject, snap.access.parent, e}
	signal := PageSheetSignal{&SheetSignalData{}}
	mut ok := true
	write(change, signal) or { ok = false }
	// Archive removes the page from signed lookup. Never redirect or
	// expose the old selection on its behalf.
	if ok && e.action == 'archive' {
		answer := s.end_edit(e, turn, true, true)
		cmd.close()
		return answer
	}
	next := p.snapshot() or { return s.end_edit(e, turn, false, ok) }
	still := snap.access.parent == next.access.parent && if ok {
		match e.action {
			'rename' { next.menu.rename }
			'opener' { next.menu.edit && (e.value == '' || e.value in next.choices) }
			'inherit' { next.menu.inherit }
			else { next.access.hide }
		}
	} else {
		p.permits(next, e) or { false }
	}
	return s.end_edit(e, turn, still, ok)
}

@[noinit]
pub struct PageWorkspaceQuestion {
	workspace PageWorkspace
	sheet PageSheet
	parent string
}

pub fn (p PageWorkspace) ask_delete(phone bool) !PageWorkspaceQuestion {
	snapshot := p.snapshot()!
	if !snapshot.menu.delete { return error(refused) }
	// Serialize the empty-stack check with insertion, after live readers.
	sheet := p.sheets.push_sheet(PageSheetOptions{ kind: 'confirm', phone: phone }, true)!
	return PageWorkspaceQuestion{p, sheet, snapshot.access.parent}
}

pub fn (q PageWorkspaceQuestion) dismiss(reason string) !PageSheetResult {
	return q.sheet.dismiss(reason)
}

pub fn (q PageWorkspaceQuestion) view() !PageSheetView {
	snap := q.workspace.snapshot() or {
		q.sheet.dismiss('back') or {}
		return error(refused)
	}
	if !snap.menu.delete || q.parent != snap.access.parent {
		q.sheet.dismiss('back') or {}
		return error(refused)
	}
	return q.sheet.view()
}

pub fn (q PageWorkspaceQuestion) confirm(write PageWorkspaceWriter) !PageSheetResult {
	q.view()!
	p := q.sheet.prepare(false)!
	cmd := q.workspace.sheets.cmd
	change := PageWorkspaceChange{cmd.subject, q.parent, PageWorkspaceEdit{ action: 'delete' }}
	if p.signal.aborted() { return PageSheetResult{ step: 'dropped' } }
	write(change, p.signal) or {
		q.view() or { return PageSheetResult{ step: 'dropped' } }
		return q.sheet.answer(p, false)
	}
	// Success may have removed the source. Validate the exact parent,
	// frame, grant generation and lease before proposing a destination.
	mut allowed := q.sheet.active() && !p.signal.aborted()
	mut move := PageMove{}
	if allowed {
		move = cmd.after_removal(q.parent, 'auto') or {
			allowed = false
			PageMove{}
		}
	}
	mut s := cmd.state
	s.gate.lock()
	current := s.top(q.sheet.id)
	mode := contracts.place_finish(current, !s.closed, p.signal.aborted(), true, true, allowed)
	if current { s.layers.delete_last() }
	s.gate.unlock()
	if current { cmd.close() }
	if mode == 3 { return PageSheetResult{ step: 'navigate', move: move } }
	return PageSheetResult{ step: 'dropped' }
}
