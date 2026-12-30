module durable

import hashish.internal.model { digest, field, sha, str_field }
import json2

// Each attached local conversation has one observer. Its notifications are
// hints only. The read path always starts at the consumer's saved boundary.
@[noinit]
pub struct ConversationFeed {
	runner &ConversationRunner
	room   i64
	index  &LocalIndex
pub:
	owned bool
}

struct LocalIndex {
	changed fn () @[required]
mut:
	ids   []i64
	marks []string
}

pub struct LocalPage {
pub:
	aligned bool
	entries []json2.Any
	marks   []string
	more    bool
}

fn (mut index LocalIndex) add(id i64, value json2.Any) {
	previous := if index.marks.len == 0 { '' } else { index.marks.last() }
	index.ids << id
	index.marks << sha(previous + digest(value))
}

// ConversationSession writes a single, freshly minted local entry per
// append. The store receipt must have succeeded before this runs.
fn (mut r ConversationRunner) index_committed(writes []json2.Any) {
	if r.feeds.len == 0 { return }
	for write in writes {
		record := write.as_map()
		if str_field(record, 'type') != 'entry' { continue }
		value := field(record, 'value')
		room := field(value.as_map(), 'conversationId').i64()
		if mut feed := r.feeds[room] {
			feed.add(field(value.as_map(), 'id').i64(), value)
			r.wake = room
		}
	}
}

// Only the exact open source may back a subscription. Never include a
// parent's inherited entries. Hash the ordered prefix once on attachment
// to detect a restored source, including a different prefix of equal size.
pub fn (s ConversationSession) follow_local(root string, name string, room i64, changed fn ()) !ConversationFeed {
	mut r := s.owner
	if r.store.owner.root != root || r.store.owner.name != name || room <= 0 {
		return error(agent_invalid)
	}
	r.begin()!
	defer { r.finish() }
	if !r.allows('read', room) { return error(agent_invalid) }
	state := r.store.owner.projection.memory.state
	record := state.conversations[room] or { return error(agent_invalid) }
	mut ids := []i64{}
	for id, entry in state.entries {
		if field(entry.as_map(), 'conversationId').i64() == room { ids << id }
	}
	ids.sort()
	mut index := &LocalIndex{ changed: changed }
	for id in ids {
		index.add(id, state.entries[id]!)
	}
	if !r.allows('read', room) { return error(agent_invalid) }
	r.gate.lock()
	defer { r.gate.unlock() }
	if r.closed || room in r.feeds { return error(agent_invalid) }
	r.feeds[room] = index
	return ConversationFeed{ runner: r, room: room, index: index, owned: 'owner' in record.as_map() }
}

fn (feed ConversationFeed) attached() bool {
	current := feed.runner.feeds[feed.room] or { return false }
	return !feed.runner.closed && current == feed.index
}

pub fn (feed ConversationFeed) active() bool {
	feed.runner.gate.lock()
	live := feed.attached()
	feed.runner.gate.unlock()
	if !live { return false }
	allowed := feed.runner.allows('read', feed.room)
	feed.runner.gate.lock()
	defer { feed.runner.gate.unlock() }
	return allowed && feed.attached()
}

pub fn (feed ConversationFeed) detach() {
	mut r := feed.runner
	r.gate.lock()
	defer { r.gate.unlock() }
	if feed.attached() { r.feeds.delete(feed.room) }
}

pub fn (feed ConversationFeed) page(after i64, marker string) !LocalPage {
	mut r := feed.runner
	r.begin()!
	defer { r.finish() }
	if !feed.active() { return error(agent_invalid) }
	ids := feed.index.ids
	mut lo := 0
	mut hi := ids.len
	for lo < hi {
		mid := lo + (hi - lo) / 2
		if ids[mid] <= after { lo = mid + 1 } else { hi = mid }
	}
	if (after != 0 && (lo == 0 || ids[lo - 1] != after || feed.index.marks[lo - 1] != marker))
		|| (after == 0 && marker != '') {
		return LocalPage{}
	}
	end := lo + int_min(ids.len - lo, 32)
	mut rows := []json2.Any{cap: end - lo}
	for id in ids[lo..end] {
		rows << tail_snapshot(r.store.owner.projection.memory.state.entries[id]!)
	}
	if !feed.active() { return error(agent_invalid) }
	return LocalPage{ aligned: true, entries: rows, marks: feed.index.marks[lo..end].clone(), more: end < ids.len }
}

// A recovery attempt can compare a shorter source with a prior
// committed checkpoint. Report the last local entry, never an inherited one.
pub fn (feed ConversationFeed) local_boundary() !(i64, string) {
	mut r := feed.runner
	r.begin()!
	defer { r.finish() }
	if !feed.active() { return error(agent_invalid) }
	ids := feed.index.ids
	if ids.len == 0 { return i64(0), '' }
	return ids.last(), feed.index.marks.last()
}
