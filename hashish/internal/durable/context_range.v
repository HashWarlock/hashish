module durable

// Pure replay of a visible range from Pi Durable harness/context.ts.
// See docs/vroom/PI-LICENSE. Neither a storage reader nor an authority
// boundary. The host must scope and authorize every input before replay.
import hashish.internal.model { field, str_field }
import hashish.internal.schema { schema_integer }
import json2

struct RangeRow {
	id   i64
	head i64
	raw  json2.Any
}

pub struct ContextRange {
	rows    []RangeRow
	first   i64
	current bool
	active  []json2.Any
	plan    CompactionView
}

fn range_number(obj map[string]json2.Any, key string) !i64 {
	id, problem := schema_integer(field(obj, key))
	if problem != 0 || id < 1 || id > compaction_safe { return error('Invalid context entry ID') }
	return id
}

fn range_list(obj map[string]json2.Any, key string) ![]json2.Any {
	if key !in obj { return []json2.Any{} }
	raw := field(obj, key)
	if raw !is []json2.Any { return error('Invalid context list') }
	return raw
}

fn range_system(messages []json2.Any) bool {
	for msg in messages {
		if msg is map[string]json2.Any && str_field(msg, 'role') == 'system' { return true }
	}
	return false
}

// Resolve the original system message by source identity. A replacement
// with identical text isn't the baseline. Earlier omitted system messages
// still prevent promotion of a later baseline when no head exists.
fn range_baseline(active []RangeRow, marker i64) !i64 {
	for row in active {
		if row.id <= marker { continue }
		obj := row.raw.as_map()
		system := range_system(range_list(obj, 'model')!)
		if str_field(obj, 'kind') == 'pi.system' {
			return if system { row.id } else { i64(0) }
		}
		if marker != 0 { continue }
		if system { return 0 }
		for edit in range_list(obj, 'edits')! {
			if range_system(range_list(edit.as_map(), 'messages')!) { return 0 }
		}
	}
	return 0
}

pub fn context_range(records []json2.Any, current bool) !ContextRange {
	return ContextRange{ current: true }.derive(records, current)
}

fn (r ContextRange) derive(records []json2.Any, current bool) !ContextRange {
	if records.len > compaction_limit - r.rows.len { return error('Context range too large') }
	mut rows := r.rows.clone()
	mut budget := CompactionBudget{}
	for row in rows { budget.compaction_accept(row.raw, 0)! }
	mut tail := if rows.len == 0 { i64(0) } else { rows.last().id }
	mut start := r.first
	for record in records {
		if record !is map[string]json2.Any { return error('Invalid context entry') }
		budget.compaction_accept(record, 0)!
		id := range_number(record, 'id')!
		if id <= tail || str_field(record, 'kind') == '' {
			return error('Invalid context entry order or kind')
		}
		tail = id
		head := if 'head' in record { range_number(record, 'head')! } else { i64(0) }
		if head > id { return error('Future context head') }
		if head > 0 { start = head }
		rows << RangeRow{id, head, tail_snapshot(record)}
	}
	if start < r.first { return error('Context range needs an earlier storage read') }
	kept := rows.filter(it.id >= start)
	mut active := []RangeRow{}
	mut marker := i64(0)
	mut edits := map[i64][]json2.Any{}
	for row in kept {
		// Edits on older head markers still count even though those
		// markers don't appear in the active entries.
		for edit in range_list(row.raw.as_map(), 'edits')! {
			if edit !is map[string]json2.Any { return error('Invalid context edit') }
			target := range_number(edit, 'target')!
			match str_field(edit, 'action') {
				'omit' {
					if 'messages' in edit { return error('Omission contains messages') }
					edits[target] = []json2.Any{}
				}
				'replace' {
					if 'messages' !in edit { return error('Missing context replacement') }
					edits[target] = range_list(edit, 'messages')!
				}
				else { return error('Invalid context edit action') }
			}
		}
		if row.head > 0 { marker = row.id }
	}
	if marker != 0 {
		for row in kept {
			if row.id == marker {
				active << row
				break
			}
		}
	}
	for row in kept {
		if row.head == 0 { active << row }
	}
	baseline := range_baseline(active, marker)!
	mut entries := []CompactionEntry{cap: active.len}
	for row in active {
		messages := edits[row.id] or { range_list(row.raw.as_map(), 'model')! }
		entries << CompactionEntry{row.id, messages, row.id == baseline && row.id !in edits}
	}
	return ContextRange{
		rows:    kept
		first:   start
		current: current
		active:  active.map(it.raw)
		plan:    compaction_view(entries, marker != 0)!
	}
}

pub fn (r ContextRange) advance(appended []json2.Any) !ContextRange {
	if !r.current || appended.len == 0 { return r }
	return r.derive(appended, true)
}

pub fn (r ContextRange) entry(id i64) ?json2.Any {
	mut low := 0
	mut high := r.rows.len
	for low < high {
		mid := low + (high - low) / 2
		if r.rows[mid].id == id { return tail_snapshot(r.rows[mid].raw) }
		if r.rows[mid].id < id { low = mid + 1 } else { high = mid }
	}
	return none
}

pub fn (r ContextRange) compaction() CompactionView {
	mut messages := []CompactionMessage{cap: r.plan.messages.len}
	for item in r.plan.messages {
		messages << CompactionMessage{ ...item, raw: tail_snapshot(item.raw) }
	}
	return CompactionView{ ...r.plan, messages: messages }
}

pub fn (r ContextRange) view() !map[string]json2.Any {
	ordered := compaction_order(r.plan.messages)!
	mut messages := []json2.Any{cap: ordered.len}
	mut users_only := true
	mut found := false
	mut budget := CompactionBudget{}
	for item in ordered {
		budget.compaction_accept(item.raw, 0)!
		if !found && item.role == 'system' {
			found = true
			if users_only || item.entry_id == r.plan.baseline {
				messages.prepend(tail_snapshot(item.raw))
				continue
			}
		}
		users_only = users_only && item.role == 'user'
		messages << tail_snapshot(item.raw)
	}
	mut contributions := []json2.Any{cap: r.active.len}
	mut start := 0
	for row in r.plan.rows {
		contributions << json2.Any(r.plan.messages[start..row.end].map(tail_snapshot(it.raw)))
		start = row.end
	}
	head := if r.plan.marker > 0 { tail_snapshot(r.active[0]) } else { json2.Any(json2.null) }
	return {
		'head':          head
		'entries':       json2.Any(r.active.map(tail_snapshot(it)))
		'contributions': json2.Any(contributions)
		'messages':      json2.Any(messages)
	}
}
