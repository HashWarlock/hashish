module roomboard

// A text view is a capability on one incarnation of an item. Live edits
// merge non-overlapping Unicode spans and write the board row atomically.
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.sqlite
import json2
import rand

const text_schema = 'CREATE TABLE IF NOT EXISTS board_text(item TEXT PRIMARY KEY, lineage TEXT NOT NULL)'

fn text_started(db &sqlite.Connection, id string) ! {
	if db.query('SELECT 1 FROM board_text WHERE item=?', [id])!.len == 0 {
		one(db, 'INSERT INTO board_text VALUES(?,?)', [id, rand.uuid_v4()])!
	}
}

fn text_retire(db &sqlite.Connection, id string) ! {
	stmt := db.prepare('DELETE FROM board_text WHERE item=?')!
	defer { stmt.close() }
	stmt.delete_rows([id])!
}

struct CurrentText {
	lineage  string
	word     string
	z        i64
	revision i64
	epoch    i64
}

fn (s Hold) text_row(id string, create bool) !CurrentText {
	if !s.live() { return error(unavailable) }
	b := s.b
	generation := b.enter(0)!
	defer { b.leave() }
	mut db := b.connect(false, create)!
	defer { db.close() }
	meta := b.meta(db, false)!
	row := find_row(db, id, false)!
	if row.id != id { return error(unavailable) }
	body := field(row.content()!, 'body').as_map()
	if str_field(body, 'kind') != 'text' { return error(unavailable) }
	if create {
		db.exec(text_schema)!
		text_started(db, id)!
	}
	table := db.query('SELECT lineage FROM board_text WHERE item=?', [id])!
	if table.len != 1 || table[0][0].len != 36 { return error(unavailable) }
	b.finish(0, generation)!
	if !s.live() { return error(unavailable) }
	db.commit()!
	return CurrentText{table[0][0], str_field(body, 'text'), row.z, meta.revision, generation}
}

struct Editor {
mut:
	closed bool
	base   string
	next   i64 = 1
}

@[noinit]
pub struct TextView {
	hold    Hold
	item    string
	epoch   i64
	z       i64
	lineage string
	state   &Editor
}

pub struct TextSnapshot {
pub:
	text     string
	lineage  string
	revision i64
	next     i64
}

pub fn (s Hold) text_open(id string) !TextView {
	item_id(json2.Any(id))!
	row := s.text_row(id, true) or { return error(unavailable) }
	return TextView{s, id, row.epoch, row.z, row.lineage, &Editor{ base: row.word }}
}

pub fn (v TextView) close() {
	mut e := v.state
	e.closed = true
	e.base = ''
}

fn (v TextView) head(seq i64) !CurrentText {
	if v.state.closed { return error(unavailable) }
	row := v.hold.text_row(v.item, false) or { return error(unavailable) }
	if !contracts.board_text_current(!v.state.closed && v.hold.live(), row.z == v.z, row.lineage == v.lineage, v.epoch, row.epoch, seq, v.state.next) {
		return error(unavailable)
	}
	return row
}

pub fn (v TextView) snapshot() !TextSnapshot {
	row := v.head(v.state.next)!
	mut e := v.state
	e.base = row.word
	return TextSnapshot{row.word, row.lineage, row.revision, e.next}
}

fn rebased(base string, current string, start int, remove int, insert string) !string {
	before := base.runes()
	now := current.runes()
	mut prefix := 0
	for prefix < before.len && prefix < now.len && before[prefix] == now[prefix] { prefix++ }
	mut tail := 0
	for tail < before.len - prefix && tail < now.len - prefix && before[before.len - tail - 1] == now[now.len - tail - 1] {
		tail++
	}
	at := contracts.board_splice(before.len, start, remove, prefix, before.len - prefix - tail, now.len - prefix - tail)
	if at < 0 { return error(conflict) }
	result := now[..at].string() + insert + now[at + remove..].string()
	words(json2.Any(result))!
	return result
}

pub fn (v TextView) splice(sequence i64, start int, remove int, insert string) !TextSnapshot {
	row := v.head(sequence)!
	if insert != '' { words(json2.Any(insert))! }
	next := rebased(v.state.base, row.word, start, remove, insert)!
	s := v.hold
	if !s.live() { return error(unavailable) }
	receipt := s.b.edit_at('change', [json2.Any({
		'item': json2.Any(v.item)
		'text': next
	})], row.revision, v.epoch)!
	mut e := v.state
	e.base = next
	e.next++
	return TextSnapshot{next, row.lineage, receipt.revision, e.next}
}
