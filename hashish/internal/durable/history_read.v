module durable

// Pi plugins/context/history-read.ts. The host binds the root, session
// and conversation. An opaque cursor can only carry two numeric bounds.
import encoding.base64
import hashish.internal.contracts
import hashish.internal.model { encode, field, sha, str_field, strings_any }
import hashish.internal.schema { schema_integer }
import json2
import os

const read_tool_name = 'pi__context__tools__read'
const cursor_error = 'context: invalid range cursor; pass the next value from ' + read_tool_name
const no_earlier = 'No compaction or handoff yet: the whole conversation is in your context.'

struct HistoryRead {
	mode     string
	ids      []i64
	around   int
	from     i64
	to       i64
	limit    int
	count    int
	capacity int
}

fn history_number(v json2.Any, max i64, min i64) !i64 {
	n, bad := schema_integer(v)
	if bad != 0 || n < min || n > max { return error(quote_denied) }
	return n
}

fn history_bound(row map[string]json2.Any, key string, max i64, fallback i64) !i64 {
	if key !in row { return fallback }
	return history_number(field(row, key), max, if key == 'around' { i64(0) } else { i64(1) })!
}

fn history_cursor(from i64, to i64) string {
	mut data := {
		'from': json2.Any(from)
	}
	if to != 0 { data['to'] = to }
	return base64.url_encode_str(encode(data))
}

fn cursor_bounds(cursor string) !(i64, i64) {
	if cursor.len !in 1 .. 2001 || !cursor.bytes().all(it.is_alnum() || it in [45, 95]) || cursor.len % 4 == 1 {
		return error(cursor_error)
	}
	value := base64.url_decode_str(cursor)
	if base64.url_encode_str(value) != cursor { return error(cursor_error) }
	row := parse_jsonl_request(value) or { return error(cursor_error) }
	query_keys(row, ['from', 'to']) or { return error(cursor_error) }
	first := history_number(field(row, 'from'), jsonl_safe_max, 1) or { return error(cursor_error) }
	last := history_bound(row, 'to', jsonl_safe_max, 0) or { return error(cursor_error) }
	return first, last
}

fn history_args(raw string) !HistoryRead {
	row := parse_jsonl_request(raw) or { return error(quote_denied) }
	query_keys(row, ['mode', 'entries', 'around', 'from', 'to', 'limit', 'cursor', 'count']) or { return error(quote_denied) }
	mode := str_field(row, 'mode')
	mut ids := []i64{}
	if 'entries' in row {
		items := field(row, 'entries')
		if items !is []json2.Any || items.as_array().len > 20 { return error(quote_denied) }
		for value in items.as_array() { ids << history_number(value, jsonl_safe_max, 1)! }
	}
	around := int(history_bound(row, 'around', 5, 0)!)
	limit := int(history_bound(row, 'limit', 50, 20)!)
	count := int(history_bound(row, 'count', 20, 10)!)
	mut first := history_bound(row, 'from', jsonl_safe_max, 0)!
	mut last := history_bound(row, 'to', jsonl_safe_max, 0)!
	if 'cursor' in row {
		cursor := field(row, 'cursor')
		if cursor !is string || cursor.str().len > 2000 { return error(cursor_error) }
		if mode == 'range' {
			at, upper := cursor_bounds(cursor)!
			first = at
			if last == 0 { last = upper }
		}
	}
	if mode == 'items' && ids.len == 0 { return error('context: items needs entries') }
	if mode == 'range' && first == 0 { return error('context: range needs from (or a cursor)') }
	capacity := contracts.history_read_capacity(['items', 'range', 'tail'].index(mode) + 1, ids.len, around, limit, count)
	if capacity == 0 { return error(quote_denied) }
	return HistoryRead{mode, ids, around, first, last, limit, count, capacity}
}

struct HistoryPage {
mut:
	rows     []json2.Any
	boundary i64
	next     i64
	note     string
}

fn (reader &JsonlReader) history_scan(room i64, low i64, high i64, descending bool, limit int) ![]json2.Any {
	if high < 0 || (high != 0 && low > high) { return []json2.Any{} }
	scan := JsonlScan{ desc: descending, after: if descending { jsonl_last } else { jsonl_first }, limit: limit }
	entries := reader.visible_entries(scan, room, low, if high == 0 { jsonl_safe_max } else { high }, false)!
	return entries[..int_min(entries.len, limit)]
}

fn (reader &JsonlReader) history_page(room i64, args HistoryRead) !HistoryPage {
	mut page := HistoryPage{}
	match args.mode {
		'items' {
			mut seen := map[i64]bool{}
			mut found := map[i64]json2.Any{}
			mut missing := []string{}
			for id in args.ids {
				if id in seen { continue }
				seen[id] = true
				record := reader.history_scan(room, id, id, false, 1)!
				if record.len == 0 {
					missing << '#' + id.str()
					continue
				}
				found[id] = record[0]
				if args.around == 0 { continue }
				before := contracts.history_exclusive_end(id, 0)
				for entry in reader.history_scan(room, 1, before, true, args.around)! {
					found[field(entry.as_map(), 'id').i64()] = entry
				}
				if id == jsonl_safe_max { continue }
				for entry in reader.history_scan(room, id + 1, 0, false, args.around)! {
					found[field(entry.as_map(), 'id').i64()] = entry
				}
			}
			mut order := found.keys()
			order.sort()
			for id in order { page.rows << found[id]! }
			if missing.len != 0 {
				page.note = 'Not in this conversation: ' + missing.join(', ') + '.'
			}
		}
		'range' {
			rows := reader.history_scan(room, args.from, args.to, false, args.limit + 1)!
			if rows.len > args.limit { page.next = field(rows[args.limit].as_map(), 'id').i64() }
			page.rows = rows[..int_min(rows.len, args.limit)].clone()
		}
		'tail' {
			page.boundary = reader.last_visible(room, jsonl_last, true)!.head
			if page.boundary == 0 {
				page.note = no_earlier
			} else {
				high := contracts.history_exclusive_end(page.boundary, 0)
				page.rows = reader.history_scan(room, 1, high, true, args.count)!.reverse()
			}
		}
		else { return error(quote_denied) }
	}
	if page.rows.len > args.capacity { return error(quote_denied) }
	return page
}

fn (r &ConversationRunner) history_access(parts []JsonlSegment) bool {
	for part in parts {
		if !r.allows('read', part.id) { return false }
	}
	r.gate.lock()
	live := !r.closed
	r.gate.unlock()
	return parts.len > 0 && live
}

pub fn (s ConversationSession) history_source() string {
	return sha(os.real_path(s.owner.store.owner.root) + '\x00' + s.owner.store.owner.name)
}

pub fn (feed ConversationFeed) bound_history(session ConversationSession, room i64) bool {
	return feed.runner == session.owner && feed.room == room && feed.active()
}

// A visible entry may be inherited. The scan already enforces the fork
// bounds. Check ownership and each cutoff once more before projecting a
// private copy into the requested conversation's quote renderer.
fn (page HistoryPage) quotes(room i64, chain []JsonlSegment) !json2.Any {
	mut rows := []json2.Any{cap: page.rows.len}
	mut upper := map[i64]i64{}
	for part in chain { upper[part.id] = part.upper }
	for entry in page.rows {
		row := entry.as_map()
		bound := upper[field(row, 'conversationId').i64()] or { return error(quote_denied) }
		if field(row, 'id').i64() > bound { return error(quote_denied) }
		if field(row, 'conversationId').i64() == room {
			rows << entry
		} else {
			mut copy_row := row.clone()
			copy_row['conversationId'] = room
			rows << json2.Any(copy_row)
		}
	}
	return render_history(room, rows)!
}

pub fn (s ConversationSession) read_history(room i64, raw string) !json2.Any {
	args := history_args(raw)!
	mut r := s.owner
	r.begin() or { return error(quote_denied) }
	defer { r.finish() }
	reader := r.store.owner.projection.memory.snapshot_reader()!
	chain := reader.lineage(room, jsonl_last) or { return error(quote_denied) }
	if !r.history_access(chain) { return error(quote_denied) }
	page := reader.history_page(room, args) or { return error(quote_denied) }
	quotes := page.quotes(room, chain)!.as_map()
	omitted := field(quotes, 'omitted').i64()
	next := contracts.history_next_entry(args.mode == 'range', omitted, page.next)
	mut result := {
		'mode':      json2.Any(args.mode)
		'entries':   field(quotes, 'entries')
		'truncated': field(quotes, 'truncated')
	}
	if page.boundary != 0 { result['boundary'] = page.boundary }
	mut notes := []string{}
	if page.note != '' { notes << page.note }
	if field(quotes, 'truncated').bool() {
		notes << 'Output budget reached: later text was cut. Use range to read other entries.'
	}
	if next > 0 {
		cursor := history_cursor(next, args.to)
		result['next'] = cursor
		notes << 'More: ' + read_tool_name + ' mode range with cursor "' + cursor + '".'
	}
	result['notes'] = strings_any(notes)
	if !r.history_access(chain) { return error(quote_denied) }
	return json2.Any(result)
}
