module chord

// Ordered members and merge walk from Pi Chord (MIT, docs/vroom/PI-LICENSE).
// Keep the order total by appending key fields absent from the sort order.
import encoding.utf16
import hashish.internal.contracts
import json2
import math

pub struct RowOrder {
pub:
	key        []string
	order      []string
	descending bool
}

struct OrderColumn {
	name string
	key  bool
}

struct OrderCell {
	kind  int
	units []u16
	value f64
}

struct OrderedEntry {
	row   json2.Any
	key   string
	cells []OrderCell
	desc  bool
}

const bad_order = 'Invalid ordered rows'

fn (spec RowOrder) columns() ![]OrderColumn {
	if spec.key.len == 0 || spec.order.len > 64 || spec.key.len > 64 {
		return error(bad_order)
	}
	mut names := []string{}
	for fields in [spec.order, spec.key] {
		mut seen := map[string]bool{}
		for field in fields {
			if field.len > 256 || field in seen { return error(bad_order) }
			seen[field] = true
			if field !in names { names << field }
		}
	}
	return names.map(OrderColumn{it, it in spec.key})
}

// All order fields are required scalars of one type. Numeric key equality
// follows JS Number, including both signs of zero. Frame each key part
// separately so composite keys cannot collide on embedded separators.
fn order_cell(value json2.Any, key bool) !(OrderCell, string) {
	match value {
		string {
			return OrderCell{kind: 1, units: utf16.encode(value)}, if key { value } else { '' }
		}
		bool {
			n := if value { 1 } else { 0 }
			return OrderCell{kind: 2, value: f64(n)}, n.str()
		}
		[]json2.Any, map[string]json2.Any, json2.Null { return error(bad_order) }
		else {
			n := value.f64()
			bits := if n > 0 || n < 0 { math.f64_bits(n) } else { u64(0) }
			return OrderCell{kind: 3, value: n}, if key { bits.str() } else { '' }
		}
	}
}

fn compare_entries(a &OrderedEntry, b &OrderedEntry) int {
	direction := if a.desc { -1 } else { 1 }
	for i, left in a.cells {
		right := b.cells[i]
		if left.kind == 1 {
			for at, unit in left.units {
				if at >= right.units.len || unit > right.units[at] { return direction }
				if unit < right.units[at] { return -direction }
			}
			if left.units.len < right.units.len { return -direction }
		} else {
			if left.value < right.value { return -direction }
			if left.value > right.value { return direction }
		}
	}
	return 0
}

fn (spec RowOrder) entries(rows []json2.Any, columns []OrderColumn, mut kinds []int, ordered bool) ![]OrderedEntry {
	if rows.len > 65536 { return error(bad_order) }
	json_budget(json2.Any(rows), 0, 2097152)!
	mut seen := map[string]bool{}
	mut items := []OrderedEntry{cap: rows.len}
	for raw in rows {
		if raw !is map[string]json2.Any { return error(bad_order) }
		mut cells := []OrderCell{cap: columns.len}
		mut identity := ''
		for at, column in columns {
			field := raw[column.name] or { return error(bad_order) }
			cell, part := order_cell(field, column.key)!
			if kinds[at] != 0 && kinds[at] != cell.kind { return error(bad_order) }
			kinds[at] = cell.kind
			cells << cell
			if column.key { identity += part.len.str() + ':' + part }
		}
		// Publication rejects duplicate keys. Pi's lower-level splice
		// operation also accepts nondecreasing snapshots with repeats.
		if !ordered {
			if identity in seen { return error(bad_order) }
			seen[identity] = true
		}
		entry := OrderedEntry{raw, identity, cells, spec.descending}
		if ordered && items.len > 0 {
			last := items.last()
			if compare_entries(&last, &entry) > 0 { return error(bad_order) }
		}
		items << entry
	}
	return items
}

pub fn (spec RowOrder) sorted(rows []json2.Any) ![]json2.Any {
	columns := spec.columns()!
	mut kinds := []int{len: columns.len}
	mut items := spec.entries(rows, columns, mut kinds, false)!
	items.sort_with_compare(compare_entries)
	return items.map(it.row)
}

// A page end is a position, not an array index or a reference to a live
// row. Keep the comparison cells private even if callers edit their copy.
@[noinit]
pub struct RowPosition {
	order RowOrder
	end   OrderedEntry
	kinds []int
}

pub fn (spec RowOrder) position(row json2.Any) !RowPosition {
	columns := spec.columns()!
	mut kinds := []int{len: columns.len}
	entries := spec.entries([row], columns, mut kinds, true)!
	return RowPosition{spec, entries[0], kinds}
}

pub fn (pos RowPosition) through(rows []json2.Any) !int {
	mut kinds := pos.kinds.clone()
	entries := pos.order.entries(rows, pos.order.columns()!, mut kinds, true)!
	mut low := 0
	mut high := entries.len
	for low < high {
		midpoint := low + (high - low) / 2
		if compare_entries(&entries[midpoint], &pos.end) <= 0 {
			low = midpoint + 1
		} else {
			high = midpoint
		}
	}
	return low
}

// Page sources compare the entire JSON value before notifying followers.
// Validate both operands before walking them, including an unchanged input.
pub fn same_json_value(a json2.Any, b json2.Any) !bool {
	json_budget(a, 0, 1048576)!
	json_budget(b, 0, 1048576)!
	return same_row_data(a, b)
}

// The JSON budget has already bounded depth and rejected nonfinite values.
// Compare by fields, independent of object insertion order or number width.
fn same_row_data(a json2.Any, b json2.Any) bool {
	match a {
		[]json2.Any {
			if b !is []json2.Any { return false }
			items := b.as_array()
			if a.len != items.len { return false }
			for i, child in a {
				if !same_row_data(child, items[i]) { return false }
			}
			return true
		}
		map[string]json2.Any {
			if b !is map[string]json2.Any { return false }
			fields := b.as_map()
			if a.len != fields.len { return false }
			for name, child in a {
				other := fields[name] or { return false }
				if !same_row_data(child, other) { return false }
			}
			return true
		}
		json2.Null { return b is json2.Null }
		bool { return b is bool && a == b.bool() }
		string { return b is string && a == b.str() }
		else {
			if b is []json2.Any || b is map[string]json2.Any || b is json2.Null || b is string || b is bool {
				return false
			}
			return !(a.f64() < b.f64() || a.f64() > b.f64())
		}
	}
}

pub struct OrderedChange {
pub:
	rows []json2.Any
	ops  []json2.Any
}

struct RowSplice {
mut:
	at      int = -1
	removed int
	rows    []json2.Any
}

fn (mut p RowSplice) flush(mut ops []json2.Any) {
	if p.at < 0 { return }
	ops << json2.Any([json2.Any('p'), json2.Any([]json2.Any{}), json2.Any(p.at),
		json2.Any(p.removed), json2.Any(p.rows)])
	p.at = -1
	p.removed = 0
	p.rows = []json2.Any{}
}

// Both snapshots must be nondecreasing. Use sorted to enforce unique keys on publication.
// Return an independent array retaining
// the old row values at unchanged keys. The input arrays stay untouched.
pub fn (spec RowOrder) sorted_splices(before []json2.Any, after []json2.Any) !OrderedChange {
	columns := spec.columns()!
	mut kinds := []int{len: columns.len}
	old := spec.entries(before, columns, mut kinds, true)!
	next := spec.entries(after, columns, mut kinds, true)!
	mut rows := after.clone()
	mut ops := []json2.Any{}
	mut pending := RowSplice{}
	mut i := 0
	mut j := 0
	for i < old.len || j < next.len {
		both := i < old.len && j < next.len
		same := both && old[i].key == next[j].key
		equal := same && same_row_data(old[i].row, next[j].row)
		earlier := both && !same && compare_entries(&old[i], &next[j]) < 0
		step := contracts.ordered_step(i < old.len, j < next.len, same, equal, earlier)
		if step == 1 {
			rows[j] = old[i].row
			pending.flush(mut ops)
		} else {
			if pending.at < 0 { pending.at = j }
			if step == 2 || step == 3 { pending.removed++ }
			if step == 2 || step == 4 { pending.rows << next[j].row }
		}
		i = contracts.ordered_cursor(i, old.len, step, true)
		j = contracts.ordered_cursor(j, next.len, step, false)
	}
	pending.flush(mut ops)
	return OrderedChange{rows, ops}
}

// Send a complete root if the delta decoder's operation, copying or
// input budget would be exceeded, and always after an interruption.
pub fn ordered_update(change OrderedChange, failed bool, fresh bool, recovering bool,
	previous_count int) (bool, []json2.Any) {
	mut bounded := change.ops.len <= 512 && previous_count >= 0
		&& (i64(previous_count) + change.rows.len) * change.ops.len <= 4194304
	if bounded {
		json_budget(json2.Any(change.ops), -4, 2097152) or { bounded = false }
	}
	mode := contracts.ordered_frame(failed, fresh, recovering, change.ops.len > 0, bounded)
	if mode == 2 { return true, [json2.Any([json2.Any('r'), json2.Any(change.rows)])] }
	if mode == 3 { return true, change.ops }
	return mode == 1, []json2.Any{}
}

// The publisher sorts each successful snapshot once. Each subscription
// uses its own last delivered value, even if other subscribers fell behind.
pub fn (spec RowOrder) advance_rows(previous json2.Any, current json2.Any, failed bool,
	fresh bool, recovering bool) !(bool, []json2.Any) {
	if failed { return ordered_update(OrderedChange{}, true, fresh, recovering, 0) }
	if current !is []json2.Any { return error(bad_order) }
	if fresh || recovering {
		return ordered_update(OrderedChange{rows: current.as_array()}, false, fresh, recovering, 0)
	}
	if previous !is []json2.Any { return error(bad_order) }
	old := previous.as_array()
	change := spec.sorted_splices(old, current.as_array())!
	return ordered_update(change, false, false, false, old.len)
}
