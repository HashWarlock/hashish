module roomboard

// Undo belongs to one page handle. Only the changes that the store
// actually applied enter its stacks. Never retain outstanding requests.
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, str_field }
import json2

struct Part {
	id     string
	z      i64
	before string
	after  string
}

struct Gesture {
	op    int
	parts []Part
	size  int
}

struct History {
mut:
	done   []Gesture
	undone []Gesture
}

fn gesture(op int, parts []Part) Gesture {
	if parts.len == 0 { return Gesture{} }
	mut size := if op == 2 {
		'{"kind":"change","before":[],"after":[]}'.len
	} else {
		'{"kind":"erase","items":[]}'.len
	}
	if op == 1 { size -= 2 }
	for i, p in parts {
		size += p.before.len + p.after.len
		if i > 0 { size += if op == 2 { 2 } else { 1 } }
		if size > 524288 { return Gesture{} }
	}
	return Gesture{op, parts, size}
}

fn append_entry(mut stack []Gesture, entry Gesture) {
	if entry.op == 0 || entry.parts.len == 0 || entry.size <= 0 { return }
	mut combined := 2 + entry.size
	for older in stack { combined += older.size + 1 }
	for {
		match contracts.board_history(entry.size + 2, stack.len, combined) {
			1 {
				stack << entry
				return
			}
			2 {
				if stack.len == 0 { return }
				combined -= stack[0].size + 1
				stack.delete(0)
			}
			else { return }
		}
	}
}

fn (mut h History) record(op int, parts []Part, modified bool) {
	if op >= 5 {
		h.done.clear()
		h.undone.clear()
		return
	}
	if !modified { return }
	h.undone.clear()
	append_entry(mut h.done, gesture(op, parts))
}

fn (g Gesture) requests(undo bool) ![]Request {
	mut requests := []Request{}
	for j in 0 .. g.parts.len {
		// Reverse multiple edits to the same field in a single gesture.
		i := if undo && g.op == 2 { g.parts.len - 1 - j } else { j }
		p := g.parts[i]
		if g.op == 2 {
			raw := parse_json(if undo { p.before } else { p.after })!
			requests << request(2, raw)!
		} else {
			requests << Request{ id: p.id }
		}
	}
	return requests
}

// A recreated ID is a different object. Also preserve intervening edits
// to the exact fields the local undo would overwrite.
fn applicable(part Part, row Row, op int, undo bool) !bool {
	if part.z != row.z || part.id != row.id { return false }
	if op != 2 { return true }
	present := row.content()!
	expected := parse_json(if undo { part.after } else { part.before })!.as_map()
	for key, value in expected {
		if key == 'item' { continue }
		if key == 'text' {
			if str_field(field(present, 'body').as_map(), 'text') != value.str() { return false }
		} else if key in style_keys {
			if str_field(field(present, 'style').as_map(), key) != value.str() { return false }
		} else if field(present, key).f64() != value.f64() {
			return false
		}
	}
	return true
}

fn (b Board) step(undo bool, expected i64) !Receipt {
	return b.step_at(undo, expected, 0)!
}

fn (b Board) step_at(undo bool, expected i64, epoch i64) !Receipt {
	mut state := b.state
	if !state.open || state.busy { return error(unavailable) }
	stack := if undo { state.history.done } else { state.history.undone }
	if stack.len == 0 { return error('No board gesture') }
	entry := stack.last()
	op := contracts.board_inverse(entry.op, undo)
	generation := b.enter(op)!
	defer { b.leave() }
	if epoch != 0 && generation != epoch { return error(unavailable) }
	args := entry.requests(undo)!
	result := b.write(op, args, expected, generation, entry, undo) or { return public_error(err) }
	mut used := []Part{}
	for i in result.applied {
		at := if undo && op == 2 { entry.parts.len - 1 - i } else { i }
		used << entry.parts[at]
	}
	if undo {
		state.history.done.pop()
		if op == 2 { used.reverse_in_place() }
		append_entry(mut state.history.undone, gesture(entry.op, used))
	} else {
		state.history.undone.pop()
		append_entry(mut state.history.done, gesture(entry.op, used))
	}
	return result.receipt
}

pub fn (b Board) undo(expected i64) !Receipt {
	return b.step(true, expected)!
}

pub fn (b Board) redo(expected i64) !Receipt {
	return b.step(false, expected)!
}

fn changed_part(row Row, previous map[string]json2.Any, next map[string]json2.Any) Part {
	return Part{row.id, row.z, encode(previous), encode(next)}
}
