module roomboard

import hashish.internal.contracts
import hashish.internal.dashboard
import json2
import math

pub struct Read {
pub:
	after  i64 = -1
	first  int = 5000
	region ?dashboard.BoardRect
}

pub struct Page {
pub:
	revision i64
	items    []json2.Any
	more     int
}

fn (b Board) snapshot(args Read, generation i64) !Page {
	mut db := b.connect(false, false)!
	defer { db.close() }
	meta := b.meta(db, false)!
	statement := if args.after < 0 { by_z } else { above }
	params := if args.after < 0 { []string{} } else { [args.after.str()] }
	rows := db.query_limited(statement, params, 5000, 67108864)!
	mut items := []json2.Any{}
	mut more := 0
	for r in rows {
		row := decode_row(r)!
		if row.z >= meta.next_z { return error(unavailable) }
		if region := args.region {
			data := row.content()!
			rect := box(data)!
			if !rect.meets(region)! { continue }
		}
		if items.len >= args.first {
			more++
			continue
		}
		items << row.expose()!
	}
	b.finish(0, generation)!
	return Page{meta.revision, items, more}
}

pub fn (b Board) read(args Read) !Page {
	if args.after < -9007199254740991 || args.after > 9007199254740991 || args.first < 1 || args.first > 5000 {
		return error(invalid)
	}
	if r := args.region {
		if r.rotation != 0 || ![r.x, r.y, r.w, r.h].all(math.is_finite(it))
			|| math.abs(r.x) > 1e6 || math.abs(r.y) > 1e6 || r.w < 0 || r.w > 2e6 || r.h < 0 || r.h > 2e6 {
			return error(invalid)
		}
	}
	generation := b.enter(0)!
	defer { b.leave() }
	return b.snapshot(args, generation) or { return error(unavailable) }
}

struct Outcome {
	receipt Receipt
	parts   []Part
	applied []int
}

fn public_error(err IError) IError {
	allowed := [invalid, conflict, 'fullItems', 'fullPoints', 'fullText', 'notText']
	return if err.msg() in allowed { error(err.msg()) } else { error(unavailable) }
}

fn (b Board) write(op int, requests []Request, expected i64, generation i64, history Gesture, undo bool) !Outcome {
	mut db := b.connect(false, true)!
	defer { db.close() }
	meta := b.meta(db, op == 7)!
	if contracts.board_revision(meta.revision, expected, false) < 0 { return error(conflict) }
	db.exec(text_schema)!
	mut z := meta.next_z
	mut seen := map[string]bool{}
	mut answers := []string{}
	mut parts := []Part{}
	mut applied := []int{}
	author := b.scope.author()
	mut modified := false
	mut writes := []Row{}
	mut removed := []string{}
	if op == 5 || op == 7 {
		modified = (op == 7 && !meta.retired) || db.query('SELECT 1 FROM items LIMIT 1', [])!.len > 0 || db.query('SELECT 1 FROM erased LIMIT 1', [])!.len > 0
		db.exec('DELETE FROM items; DELETE FROM erased; DELETE FROM board_text;')!
	}
	for i, req in requests {
		id := req.id
		current := find_row(db, id, false)!
		saved := if op == 4 { find_row(db, id, true)! } else { Row{} }
		action := contracts.board_apply(op, id in seen, current.id != '', saved.id != '')
		seen[id] = true
		if action == 0 { continue }
		if action == 1 {
			answers << id
			continue
		}
		if history.op != 0 {
			at := if op == 2 && undo { history.parts.len - 1 - i } else { i }
			row := if op == 4 { saved } else { current }
			if !applicable(history.parts[at], row, op, undo)! { continue }
		}
		match op {
			1 {
				row := make_row(id, z, author, req.data)!
				z = contracts.board_next_z(z, 1)
				if z < 0 { return error(unavailable) }
				row.save(db, false)!
				writes << row
				parts << Part{id, row.z, row.data, ''}
			}
			2 {
				data, previous := patched(current.content()!, req.data)!
				row := make_row(id, current.z, current.author, data)!
				one(db, 'UPDATE items SET data=?,chars=? WHERE item=?', [row.data, row.chars.str(),
					id])!
				parts << changed_part(row, previous, req.data)
				writes << row
			}
			3 {
				current.content()!
				one(db, 'DELETE FROM items WHERE item=?', [id])!
				current.save(db, true)!
				if current.chars > 0 { text_retire(db, id)! }
				removed << id
				parts << Part{id, current.z, current.data, ''}
			}
			4 {
				saved.expose()!
				saved.save(db, false)!
				writes << saved
				one(db, 'DELETE FROM erased WHERE item=?', [id])!
				parts << Part{id, saved.z, saved.data, ''}
			}
			else { return error(invalid) }
		}
		modified = true
		answers << id
		applied << i
	}
	if op == 3 { prune(db)! }
	budgets(db)!
	revision := contracts.board_revision(meta.revision, expected, modified)
	if revision < 0 { return error(conflict) }
	if modified {
		one(db, 'UPDATE scope SET revision=?,next_z=?,retired=? WHERE instance=?',
			[revision.str(), z.str(), if op == 7 { '1' } else { '0' }, meta.instance])!
	}
	b.finish(op, generation)!
	db.commit()!
	if modified {
		mut owner := b.state
		if mut live := owner.feed {
			live.apply(meta.revision, revision, op, writes, removed)
		}
	}
	return Outcome{Receipt{revision, answers, modified}, parts, applied}
}

// Changes and item bodies use the Pi canvas data shapes. A caller cannot
// supply an identity, request a different board or set a stacking ordinal.
pub fn (b Board) edit(action string, values []json2.Any, expected i64) !Receipt {
	return b.edit_at(action, values, expected, 0)!
}

fn (b Board) edit_at(action string, values []json2.Any, expected i64, epoch i64) !Receipt {
	op := match action {
		'add' { 1 }
		'change' { 2 }
		'erase' { 3 }
		'restore' { 4 }
		'clear' { 5 }
		'retire' { 7 }
		else { return error(invalid) }
	}
	if (op <= 4 && (values.len < 1 || values.len > 500)) || (op >= 5 && values.len != 0) {
		return error(invalid)
	}
	generation := b.enter(op)!
	defer { b.leave() }
	if epoch != 0 && epoch != generation { return error(unavailable) }
	mut requests := []Request{}
	for value in values { requests << request(op, value)! }
	outcome := b.write(op, requests, expected, generation, Gesture{}, false) or { return public_error(err) }
	mut state := b.state
	state.history.record(op, outcome.parts, outcome.receipt.modified)
	return outcome.receipt
}
