module roomreviews

import encoding.utf16
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.sqlite
import rand

pub struct View {
pub:
	name        string
	markdown    string
	revision    int
	floor       int
	agent_caret int = -1
	request     string
	pending     bool
	notes       []roomfs.Quoted
}

struct Batch {
	request string
	frozen  string
}

// A fold can drop all prior text and movement records. Keep each private
// note's coordinates current as part of every successful page commit.
// Deleted ranges are permanent. The source never comes from the caller.
fn shift_notes(db &sqlite.Connection, changes []Move) ! {
	for row in read_rows(db, 'SELECT owner,position,first_unit,last_unit,gone FROM notes', [], 8192)! {
		mut lo := number(row[2])!
		mut hi := number(row[3])!
		mut gone := row[4] == '1'
		if hi == 0 && lo == 0 { continue }
		for m in changes {
			lo, hi, gone = m.range(lo, hi, gone)!
		}
		change(db, "UPDATE notes SET first_unit=?,last_unit=?,gone=?,selected=CASE WHEN ?='0' THEN '' ELSE selected END WHERE owner=? AND position=?",
			[lo.str(), hi.str(), int(gone).str(), hi.str(), row[0], row[1]])!
	}
}

fn batch(db &sqlite.Connection, owner string) !Batch {
	rows := read_rows(db, 'SELECT request,frozen FROM drafts WHERE owner=?', [owner], 1)!
	if rows.len == 0 { return Batch{} }
	if !model.valid_uuid(rows[0][0]) { return error(refused) }
	return Batch{rows[0][0], rows[0][1]}
}

fn (w Editor) quoted(db &sqlite.Connection, p Page) ![]roomfs.Quoted {
	rows := read_rows(db, 'SELECT position,first_unit,last_unit,note FROM notes WHERE owner=? ORDER BY position',
		[w.scope.principal], 50)!
	if rows.len == 0 { return []roomfs.Quoted{} }
	source := utf16.encode(p.body)
	mut result := []roomfs.Quoted{cap: rows.len}
	for i, row in rows {
		start := number(row[1])!
		end := number(row[2])!
		if number(row[0])! != i || !valid_note(row[3]) { return error(refused) }
		result << live_quote(source,start,end,row[3])!
	}
	return result
}

fn live_quote(source []u16, start int, end int, text string) !roomfs.Quoted {
	if start == 0 && end == 0 { return roomfs.Quoted{ text: text, deleted: true } }
	if end <= start || !boundary(source, start) || !boundary(source, end) {
		return error('invalid/textSplitsCharacter')
	}
	mut stop := int_min(start + 2000, end)
	if !boundary(source, stop) { stop-- }
	quote := utf16.decode(source[start..stop]) + if stop < end { '…' } else { '' }
	return roomfs.Quoted{start:start,end:end,text:text,quote:quote}
}

pub fn (w Editor) view() !View {
	mut db, t := w.begin('read')!
	defer { db.close() }
	view := w.snapshot(db)!
	w.finish(db, t)!
	return view
}

fn (w Editor) snapshot(db &sqlite.Connection) !View {
	p := page(db)!
	pos := w.caret(db)!
	mut draft := Batch{}
	mut notes := []roomfs.Quoted{}
	if w.scope.kind == 'person' {
		draft = batch(db, w.scope.principal)!
		notes = w.quoted(db, p)!
		if (draft.request == '') != (notes.len == 0) { return error(refused) }
	}
	return View{p.name, p.body, p.rev, p.floor, pos, draft.request, draft.frozen != '', notes}
}

fn valid_note(text string) bool {
	return text.len <= 16000 && text.trim_space() != '' && safe(text) && text.len_utf8() <= 4000
}

// A changed batch gets a new UUID. Movement of the document alone never
// rotates it. Refuse to edit a batch with uncertain delivery.
pub fn (w Editor) note(request string, revision int, start int, end int, text string) !string {
	return w.note_selection(request, revision, Selection{start: start, end: end}, text)
}

// Persist the visible words only when the host can prove they map to
// this exact range. Legacy or whole-block notes stay unhighlighted.
pub fn (w Editor) note_selection(request string, revision int, selection Selection, text string) !string {
	start, end := selection.start, selection.end
	if !valid_note(text) || start < 0 || end <= start { return error(refused) }
	mut db, t := w.begin('note')!
	defer { db.close() }
	p := page(db)!
	owner := w.scope.principal
	draft := batch(db, owner)!
	if request != draft.request || draft.frozen != '' { return error(conflict) }
	count := number(read_rows(db, 'SELECT count(*) FROM notes WHERE owner=?', [owner], 1)![0][0])!
	if !contracts.document_batch(false, count + 1)
		|| number(read_rows(db, 'SELECT count(*) FROM notes', [], 1)![0][0])! >= 8192 {
		return error(refused)
	}
	lo, hi := rebase(db, p, revision, start, end)!
	source := utf16.encode(p.body)
	if !boundary(source, lo) || !boundary(source, hi) { return error(refused) }
	mut selected := ''
	if selection.exact {
		if selection.selected.len !in 1 .. 8001 || !safe(selection.selected) { return error(refused) }
		mapped := line_map(p.body)
		a, b := mapped.rendered(lo), mapped.rendered(hi)
		if b <= a || b - a > 20000 || mapped.live(a) != lo || mapped.live(b) != hi { return error(conflict) }
		slice := utf16.encode(mapped.markdown)[a..b]
		words := utf16.encode(selection.selected)
		_, stop, match_index := find_words(slice, words, -1, 0)
		if match_index < 0 || !contracts.document_mark(0, b - a, stop, words.len, b - a) {
			return error(conflict)
		}
		selected = selection.selected
	}
	id := rand.uuid_v4()
	change(db, "INSERT INTO drafts(owner,request,frozen) VALUES(?,?,'')
		ON CONFLICT(owner) DO UPDATE SET request=excluded.request", [owner, id])!
	change(db, 'INSERT INTO notes(owner,position,first_unit,last_unit,gone,note,selected) VALUES(?,?,?,?,0,?,?)', [owner, count.str(), lo.str(), hi.str(),
		text, selected])!
	w.finish(db, t)!
	return id
}

fn clear(db &sqlite.Connection, owner string, request string) ! {
	remove(db, 'DELETE FROM notes WHERE owner=?', [owner])!
	remove(db, 'DELETE FROM drafts WHERE owner=? AND request=?', [owner, request])!
}

pub fn (w Editor) discard(request string) ! {
	if !model.valid_uuid(request) { return error(refused) }
	mut db, t := w.begin('discard')!
	defer { db.close() }
	b := batch(db, w.scope.principal)!
	if b.request != request || b.frozen != '' { return error(conflict) }
	clear(db, w.scope.principal, request)!
	w.finish(db, t)!
}

// Deleting one private note invalidates every in-flight command for
// the previous batch. Never mutate a batch with uncertain delivery.
pub fn (w Editor) remove_note(request string, position int) !string {
	if !model.valid_uuid(request) || position < 0 || position >= 50 { return error(refused) }
	mut db, t := w.begin('discard')!
	defer { db.close() }
	owner := w.scope.principal
	current := batch(db, owner)!
	if current.request != request || current.frozen != '' { return error(conflict) }
	count := number(read_rows(db, 'SELECT count(*) FROM notes WHERE owner=?', [owner], 1)![0][0])!
	if position >= count || count > 50 { return error(conflict) }
	if count == 1 {
		clear(db, owner, request)!
		w.finish(db, t)!
		return ''
	}
	change(db, 'DELETE FROM notes WHERE owner=? AND position=?', [owner, position.str()])!
	for i in position + 1 .. count {
		change(db, 'UPDATE notes SET position=? WHERE owner=? AND position=?',
			[(i - 1).str(), owner, i.str()])!
	}
	next := rand.uuid_v4()
	change(db, 'UPDATE drafts SET request=? WHERE owner=? AND request=?', [next, owner, request])!
	w.finish(db, t)!
	return next
}
