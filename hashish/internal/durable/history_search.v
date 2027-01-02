module durable

import hashish.internal.contracts
import hashish.internal.model { field }

@[noinit]
pub struct HistoryBounds {
	source     ConversationSession
	room       i64
	parent_cut i64
pub:
	before  i64
	through i64
}

// Capture the search cutoff and the newest local entry at the same
// commit. A later update must not make an earlier index look complete.
pub fn (s ConversationSession) history_bounds(room i64, explicit i64) !HistoryBounds {
	if explicit < 0 || explicit > jsonl_safe_max { return error(quote_denied) }
	mut r := s.owner
	r.begin() or { return error(quote_denied) }
	defer { r.finish() }
	reader := r.store.owner.projection.memory.snapshot_reader()!
	chain := reader.lineage(room, jsonl_last) or { return error(quote_denied) }
	if !r.history_access(chain) { return error(quote_denied) }
	before := if explicit > 0 {
		explicit
	} else {
		reader.last_visible(room, jsonl_last, true)!.head
	}
	parent_cut := if chain.len > 1 { chain[1].upper } else { i64(0) }
	end := contracts.history_exclusive_end(before, parent_cut)
	rows := reader.history_scan(room, parent_cut + 1, end, true, 1)!
	through := if rows.len > 0 { field(rows[0].as_map(), 'id').i64() } else { i64(0) }
	if !r.history_access(chain) { return error(quote_denied) }
	return HistoryBounds{s, room, parent_cut, before, through}
}

// The search index has no authority to name a sender or select a
// conversation. Only return authors for entries in this local range.
pub fn (b HistoryBounds) authors(ids []i64) !map[i64]string {
	if ids.len > 20 { return error(quote_denied) }
	mut r := b.source.owner
	r.begin() or { return error(quote_denied) }
	defer { r.finish() }
	reader := r.store.owner.projection.memory.snapshot_reader()!
	chain := reader.lineage(b.room, jsonl_last) or { return error(quote_denied) }
	if !r.history_access(chain) { return error(quote_denied) }
	mut found := map[i64]string{}
	for id in ids {
		raw := reader.state.entries[id] or { continue }
		row := raw.as_map()
		source := field(row, 'conversationId').i64()
		if contracts.history_search_hit(id <= b.through, b.room, source, id, b.before, b.parent_cut) {
			found[id] = history_author(row)!
		}
	}
	if !r.history_access(chain) { return error(quote_denied) }
	return found
}
