module durable

// Pi Durable session/session.ts and harness/context.ts. The owner gate
// covers the snapshot, both indexes and the range read. See docs/vroom/PI-LICENSE.
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

struct SessionIndex {
mut:
	warm  bool
	fence i64
	tails ConversationTails
}

struct SessionBounds {
	tail i64
	head TailEntry
}

// Imported IDs need not be in append order. Include even a parent's future
// cutoff so a late insertion cannot silently change a cached descendant.
fn (mut index SessionIndex) include_forks(state &JsonlState) {
	for _, raw in state.conversations {
		parent := query_object(raw.as_map(), 'parent') or { continue }
		at := query_id(parent, 'at') or { continue }
		if at > index.fence { index.fence = at }
	}
}

fn (mut index SessionIndex) prime(state &JsonlState) {
	if index.warm { return }
	index.include_forks(state)
	for id, _ in state.entries {
		if id > index.fence { index.fence = id }
	}
	index.warm = true
}

fn session_entry(value json2.Any) !TailEntry {
	raw := value.as_map()
	id := range_number(raw, 'id')!
	room := range_number(raw, 'conversationId')!
	head := if 'head' in raw { range_number(raw, 'head')! } else { i64(0) }
	if head > id { return error(jsonl_query_error) }
	// Keep a whole original record only for a marker. Consumers must
	// receive a copy, never a reference to the committed row.
	return TailEntry{id, room, str_field(raw, 'kind'), head, if head > 0 { raw } else { map[string]json2.Any{} }}
}

// Install runs only for accepted batches. A new projection, failed
// speculative commit or refresh gets a fresh index. Never publish drafts.
fn (mut index SessionIndex) published(part &JsonlState) {
	if !index.warm { return }
	mut changes := []TailWrite{}
	for id in part.entries.keys().sorted() {
		item := part.entries[id] or {
			index.clear()
			return
		}
		row := session_entry(item) or { TailEntry{} }
		if contracts.tail_update(index.warm, true, index.fence, id, row.id == id) != 1 {
			index.clear()
			return
		}
		index.fence = id
		// Only conversations whose lineage has already been checked
		// may skip a first storage read. The LRUs evict independently.
		if row.conversation_id in index.tails.ids.nodes || row.conversation_id in index.tails.heads.nodes {
			changes << row
		}
	}
	index.include_forks(part)
	if changes.len > 0 {
		index.tails.apply(changes) or { index.clear() }
	}
}

fn (mut index SessionIndex) clear() {
	index.warm = false
	index.fence = 0
	index.tails = ConversationTails{}
}

fn (reader &JsonlReader) last_visible(room i64, at i64, marker bool) !TailEntry {
	one := JsonlScan{ desc: true, after: jsonl_last }
	rows := reader.visible_entries(one, room, jsonl_first, at, marker)!
	if rows.len == 0 { return TailEntry{} }
	return session_entry(rows[0])!
}

fn (mut s MemoryStorage) snapshot_reader() !JsonlReader {
	if s.view == none { s.view = JsonlRecovery{ state: s.state }.reader() }
	return s.view or { return error(memory_refusal) }
}

fn (mut s MemoryStorage) capture(room i64, at i64, cache bool) !SessionBounds {
	if cache && at == 0 {
		if known := s.index.tails.ids.use(room) {
			if known == 0 { return SessionBounds{} }
			if marker := s.index.tails.heads.use(room) {
				return SessionBounds{known, marker.snapshot()}
			}
		}
	}
	reader := s.snapshot_reader()!
	if cache { s.index.prime(&s.state) }
	mut latest := i64(0)
	mut visible := false
	if at != 0 {
		visible = reader.last_visible(room, at, false)!.id == at
	} else if cache {
		latest = s.index.tails.latest(room, fn [reader, room] () !i64 {
			return reader.last_visible(room, jsonl_last, false)!.id
		})!
	} else {
		latest = reader.last_visible(room, jsonl_last, false)!.id
	}
	tail := contracts.context_tail(at == 0, latest, at, visible)
	if tail < 0 { return error('Entry is outside the visible conversation') }
	if tail == 0 { return SessionBounds{} }
	head := if cache {
		s.index.tails.marker(room, tail, fn [reader, room, tail] () !TailEntry {
			return reader.last_visible(room, tail, true)!
		})!
	} else {
		reader.last_visible(room, tail, true)!
	}
	return SessionBounds{tail, head}
}

// These two operations require the same authorized session as scanEntries.
// A cutoff must identify a visible entry, never a global or future ID.
fn (mut s MemoryStorage) session_query(request map[string]json2.Any, cache bool) !json2.Any {
	if s.closed { return error(memory_closed) }
	op := str_field(request, 'op')
	if op !in ['contextBounds', 'readContext'] {
		return s.snapshot_reader()!.query(request)!
	}
	query_keys(request, ['op', 'conversationId', 'at'])!
	room := range_number(request, 'conversationId')!
	at := if 'at' in request { range_number(request, 'at')! } else { i64(0) }
	bounds := s.capture(room, at, cache)!
	if op == 'contextBounds' {
		if bounds.tail == 0 { return json2.null }
		head := if bounds.head.id == 0 { json2.Any(json2.null) } else { tail_snapshot(bounds.head.fields) }
		return {'tail': json2.Any(bounds.tail), 'head': head}
	}
	mut rows := []json2.Any{}
	if bounds.tail != 0 {
		scan := JsonlScan{after: jsonl_first, limit: compaction_limit}
		reader := s.snapshot_reader()!
		low := if bounds.head.id == 0 { jsonl_first } else { bounds.head.head }
		rows = reader.visible_entries(scan, room, low, bounds.tail, false)!
	}
	return context_range(rows, at == 0)!.view()!
}
