module roomterminal

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { str_field }
import json2

fn (mut b Browser) drop_history() {
	b.history.reset()
	b.adjacent = 0
}

// Only sanitized display data enters the reducer. Ordinals belong to one
// room at one revision. The host resolves inherited entries at the fork.
fn history_entries(rows []Item) []durable.TailEntry {
	mut entries := []durable.TailEntry{cap: rows.len}
	for row in rows {
		entries << durable.TailEntry{
			id:              row.id.i64()
			conversation_id: 1
			kind:            row.label
			fields:          { 'message': json2.Any(row.text) }
		}
	}
	return entries
}

fn (mut b Browser) merge_rows(end int, entries []durable.TailEntry) ! {
	b.history.merge(durable.TranscriptViewWindow{
		conversation_id: 1
		before:          end - entries.len
		entries:         entries
	})!
}

// Keep the visible page and at most one neighbor. Reversing direction still
// requires a new authorized read. Only extension at the low end needs a ticket.
fn (mut b Browser) prepare_page(last int) !durable.TranscriptViewRead {
	if last == 0 || last == b.last || last == b.adjacent {
		return durable.TranscriptViewRead{}
	}
	if b.adjacent != 0 {
		b.drop_history()
		b.merge_rows(b.last, history_entries(b.rows))!
	}
	if last > b.last { return durable.TranscriptViewRead{} }
	ticket := b.history.load_earlier()!
	if !ticket.start || ticket.ascending || ticket.max_entry_id != last || ticket.limit != 20 {
		return error('Unexpected earlier page')
	}
	return ticket
}

fn (mut b Browser) accept_rows(end int, fresh []Item, ticket durable.TranscriptViewRead) ![]Item {
	entries := history_entries(fresh)
	continuing := b.history.item_version() != none
	if ticket.start {
		// Vroom's descending query returns a chronological page.
		b.history.accept_page(ticket, entries.reverse(), end > entries.len)!
	} else {
		b.merge_rows(end, entries)!
	}
	if continuing && end != b.last { b.adjacent = b.last }

	// Durable keeps the first copy on overlap. Compare every rendered field
	// with the authorized page before showing any part of a retained window.
	snapshot := b.history.snapshot()!
	mut rows := []Item{cap: fresh.len}
	for item in snapshot.items {
		if item.kind == 'earlier' { continue }
		if item.kind != 'entry' { return error('Discontinuous transcript') }
		entry := item.entry
		if entry.id > end || entry.id <= end - fresh.len { continue }
		rows << Item{entry.id.str(), entry.kind, str_field(entry.fields, 'message')}
	}
	if rows != fresh { return error('Changed message in pinned transcript') }
	return rows
}

fn (b Browser) anchor(id string) !int {
	for i, row in b.rows {
		if row.id == id { return i }
	}
	return error('Missing selected message')
}

// Move by one screenful across page boundaries with at most one read per key.
fn (mut b Browser) jump(newer bool, body int) ! {
	if b.rows.len == 0 { return }
	at := b.last - b.rows.len + b.index + 1
	target := contracts.terminal_jump(b.total, at, body, newer)
	if target <= b.last - b.rows.len || target > b.last {
		end := contracts.terminal_page(b.total, b.last, newer)
		b.page(b.room, b.revision, end)!
	}
	b.index = b.anchor(target.str())!
}
