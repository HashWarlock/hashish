module roomreviews

import encoding.utf16
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.sqlite
import time

fn allowed(kind string, action string, grant Grant) bool {
	return contracts.review_access(grant.read, grant.allow, kind == 'person', kind == 'agent',
		action in ['note', 'discard'], action == 'caret', action == 'send', grant.home,
		time.now().unix_milli(), grant.expires_ms, grant.epoch)
}

fn units(text string) int {
	mut at := 0
	mut n := 0
	for at < text.len {
		width := utf8_char_len(text[at])
		at += width
		n += 1 + int(width == 4)
	}
	return n
}

fn boundary(text []u16, pos int) bool {
	return pos >= 0 && pos <= text.len && (pos == text.len || text[pos] !in 0xdc00 .. 0xe000)
}

struct Move {
	left  int
	right int
	added int
	units int
}

fn (m Move) after() int {
	return m.left + m.added + (m.units - m.right)
}

fn (m Move) range(lo int, hi int, gone bool) !(int, int, bool) {
	a, b, lost := contracts.review_range(lo, hi, gone, m.left, m.right, m.added, m.units)
	if a < 0 { return error(conflict) }
	return a, b, lost
}

// Only disjoint edits can pass an intervening change. Never substitute a
// text search when the client's base has fallen out of the retained log.
fn rebase(db &sqlite.Connection, p Page, rev int, start int, end int) !(int, int) {
	history := movements(db,p,rev)!
	mut lo := start
	mut hi := end
	for m in history {
		lo, hi = contracts.review_rebase(lo, hi, m.left, m.right, m.added, m.units)
		if lo < 0 { return error(conflict) }
	}
	if lo < 0 || hi < lo || hi > p.units { return error(conflict) }
	return lo, hi
}

fn movements(db &sqlite.Connection, p Page, rev int) ![]Move {
	if !contracts.review_base(rev, p.floor, p.rev) { return error(conflict) }
	mut history := []Move{}
	if rev < p.rev {
		rows := read_rows(db, 'SELECT rev,step,first_unit,last_unit,added,units FROM moves WHERE rev>? ORDER BY rev,step', [rev.str()], 12800)!
		mut prior := rev
		mut next := 0
		mut length := -1
		for row in rows {
			current := number(row[0])!
			step := number(row[1])!
			if current == prior + 1 && step == 0 {
				prior = current
				next = 0
			} else if current != prior || step != next || next == 0 {
				return error(conflict)
			}
			next++
			m := Move{number(row[2])!, number(row[3])!, number(row[4])!, number(row[5])!}
			if length >= 0 && length != m.units { return error(conflict) }
			if !contracts.review_change(m.left,m.right,m.added,m.units) { return error(conflict) }
			history << m
			length = m.after()
		}
		if prior != p.rev || length != p.units { return error(conflict) }
	}
	return history
}

fn (w Editor) update(db &sqlite.Connection, t Ticket, p Page, body string, moves []Move, typing bool) !int {
	if moves.len == 0 {
		w.finish(db, t)!
		return p.rev
	}
	if !typing && body.len > 2097152 && w.current(t) { return error('invalid/tooLarge') }
	if !safe(body) || p.rev >= 2147483646 || !contracts.review_size(typing, units(body), body.len) {
		return error(refused)
	}
	rev := p.rev + 1
	mut length := p.units
	for i, m in moves {
		if m.units != length || !contracts.review_change(m.left, m.right, m.added, m.units) {
			return error(refused)
		}
		length = m.after()
		change(db, 'INSERT INTO moves VALUES(?,?,?,?,?,?)', [rev.str(), i.str(), m.left.str(),
			m.right.str(), m.added.str(), m.units.str()])!
	}
	if length != units(body) { return error(refused) }
	shift_notes(db, moves)!
	shift_caret(db, moves)!
	floor := if rev - p.floor >= 128 { rev } else { p.floor }
	if floor == rev { collapse(db)! }
	change(db, 'UPDATE page SET body=?,digest=?,units=?,rev=?,floor=? WHERE rev=?',
		[body, model.sha(body), length.str(), rev.str(), floor.str(), p.rev.str()])!
	w.finish(db, t)!
	return rev
}

pub fn (w Editor) type_at(revision int, start int, end int, text string) !int {
	if w.scope.kind != 'person' || !safe(text) { return error(refused) }
	mut db, t := w.begin('type')!
	defer { db.close() }
	p := page(db)!
	lo, hi := rebase(db, p, revision, start, end)!
	source := utf16.encode(p.body)
	move := Move{lo, hi, units(text), p.units}
	if move.after() > 2097152 && w.current(t) { return error('invalid/textTooLong') }
	if !boundary(source, lo) || !boundary(source, hi)
		|| !contracts.review_change(lo, hi, move.added, p.units) {
		return error(conflict)
	}
	body := utf16.decode(source[..lo]) + text + utf16.decode(source[hi..])
	return w.update(db, t, p, body, [move], true)
}

pub fn (w Editor) write(revision int, markdown string) !int {
	return w.apply_write(revision, markdown, true)
}

// The worker takes the current text and writes one changed stretch in
// the same transaction. Human editors still supply an exact revision.
fn (w Editor) write_current(markdown string) !int {
	if w.scope.kind != 'agent' { return error(refused) }
	return w.apply_write(0, markdown, false)
}

fn (w Editor) apply_write(revision int, markdown string, compare bool) !int {
	if markdown.len > 2097152 { return error('invalid/tooLarge') }
	if !safe(markdown) { return error(refused) }
	mut db, t := w.begin('write')!
	defer { db.close() }
	p := page(db)!
	if compare && revision != p.rev { return error(conflict) }
	if markdown == p.body {
		w.finish(db, t)!
		return p.rev
	}
	a := utf16.encode(p.body)
	b := utf16.encode(markdown)
	n := int_min(a.len, b.len)
	mut start := 0
	mut tail := 0
	for start < n && a[start] == b[start] { start++ }
	for tail < n - start && a[a.len - tail - 1] == b[b.len - tail - 1] { tail++ }
	if !boundary(a, start) { start-- }
	if !boundary(a, a.len - tail) { tail-- }
	return w.update(db, t, p, markdown, [Move{start, a.len - tail, b.len - tail - start, a.len}], false)
}

// Exact replacements operate on the latest version while holding the
// writer lock. No prefix of a failed batch becomes visible.
pub fn (w Editor) edit(edits []roomfs.Edit) !int {
	return w.apply_edits(edits, false)
}

fn (w Editor) apply_edits(edits []roomfs.Edit, detail bool) !int {
	if !contracts.document_batch(true, edits.len) { return error(refused) }
	mut db, t := w.begin('edit')!
	defer { db.close() }
	p := page(db)!
	mut body := p.body
	mut moves := []Move{}
	mut length := p.units
	for e in edits {
		if e.old.len == 0 || !safe(e.old) || !safe(e.new) || e.new.len > 2097152 {
			return error(refused)
		}
		pos := body.index(e.old) or { return w.replacement_error(t, e.old, detail, false) }
		if _ := body.index_after(e.old, pos + 1) { return w.replacement_error(t, e.old, detail, true) }
		left := units(body[..pos])
		move := Move{left, left + units(e.old), units(e.new), length}
		if !contracts.review_change(move.left, move.right, move.added, move.units) {
			return error(refused)
		}
		length = move.after()
		moves << move
		body = body[..pos] + e.new + body[pos + e.old.len..]
	}
	return w.update(db, t, p, body, moves, false)
}

fn collapse(db &sqlite.Connection) ! {
	remove(db, 'DELETE FROM moves', [])!
	// Surviving endpoints are now attached to the materialized text.
	// A deleted selection has no endpoints to attach.
	db.exec('UPDATE notes SET gone=0 WHERE last_unit>0')!
}

// The head and anchors are already materialized in the same transaction
// as each edit. Folding discards only the old coordinate transformations.
pub fn (w Editor) fold() ! {
	mut db, t := w.begin('fold')!
	defer { db.close() }
	collapse(db)!
	change(db, 'UPDATE page SET floor=rev', [])!
	w.finish(db, t)!
}

fn shift_caret(db &sqlite.Connection, moves []Move) ! {
	rows := read_rows(db, 'SELECT at_unit FROM caret', [], 1)!
	if rows.len == 0 { return }
	mut pos := number(rows[0][0])!
	for m in moves {
		lo, _ := contracts.review_rebase(pos, pos, m.left, m.right, m.added, m.units)
		pos = if lo < 0 { m.left + m.added } else { lo }
	}
	change(db, 'UPDATE caret SET at_unit=?', [pos.str()])!
}

pub fn (w Editor) move_caret(revision int, at int) ! {
	mut db, t := w.begin('caret')!
	defer { db.close() }
	p := page(db)!
	pos, _ := rebase(db, p, revision, at, at)!
	if !boundary(utf16.encode(p.body), pos) { return error(refused) }
	expires := time.now().unix_milli() + 30000
	change(db, 'INSERT OR REPLACE INTO caret VALUES(1,?,?,?,?)', [w.scope.principal,
		t.grant.epoch.str(), (if expires < t.grant.expires_ms {
			expires
		} else {
			t.grant.expires_ms
		}).str(), pos.str()])!
	w.finish(db, t)!
}

fn (w Editor) caret(db &sqlite.Connection) !int {
	rows := read_rows(db, 'SELECT actor,epoch,expires,at_unit FROM caret', [], 1)!
	if rows.len == 0 { return -1 }
	r := rows[0]
	if r[2].i64() <= time.now().unix_milli() || !model.valid_digest(r[0]) { return -1 }
	s := w.scope
	g := w.access(Check{r[0], 'agent', s.product, s.session, s.document, 'caret'})
	if !allowed('agent', 'caret', g) || g.epoch.str() != r[1] { return -1 }
	return number(r[3])!
}
