module durable

// Pi packages/durable/src/session/conversation-tails.ts (MIT, docs/vroom/PI-LICENSE).
// For one serial session that owns its writes. Publish all committed batches in
// order before the next read. A reader sharing storage with other writers must
// bypass the cache.
import hashish.internal.contracts
import json2

const latest_tail_capacity = 4096
const marker_tail_capacity = 256

pub struct ConversationTails {
mut:
	ids   TailLru[i64]
	heads TailLru[TailEntry]
}

pub struct TailParent {
pub:
	conversation_id i64
	at              i64
}

pub struct TailConversation {
pub:
	id     i64
	parent ?TailParent
}

// The remaining entry fields (model, data, edits, byTaskId) are inert JSON.
// IDs are positive, so zero denotes an absent entry or an omitted head.
pub struct TailEntry {
pub:
	id              i64
	conversation_id i64
	kind            string
	head            i64
	fields          map[string]json2.Any
}

// The session can discard the contents of task, submission and document writes.
pub struct TailUnrelated {}

pub type TailWrite = TailConversation | TailEntry | TailUnrelated

pub fn (tails &ConversationTails) size() int {
	return tails.ids.nodes.len
}

pub fn (tails &ConversationTails) markers() int {
	return tails.heads.nodes.len
}

// Peek never changes recency. None means unknown. Zero means known empty.
pub fn (tails &ConversationTails) peek(conversation_id i64) ?i64 {
	slot := tails.ids.nodes[conversation_id] or { return none }
	return slot.value
}

pub fn (mut tails ConversationTails) latest(conversation_id i64, read fn () !i64) !i64 {
	if conversation_id <= 0 { return error('Invalid conversation ID') }
	if known := tails.ids.use(conversation_id) { return known }
	found := read()!
	if found < 0 { return error('Invalid latest entry ID') }
	tails.ids.put(conversation_id, found, latest_tail_capacity)
	return found
}

// A query for an older cutoff can touch the newest marker but cannot displace
// it. The marker returned by storage may belong to an ancestor conversation.
pub fn (mut tails ConversationTails) marker(conversation_id i64, at_or_before ?i64,
	read fn () !TailEntry) !TailEntry {
	if conversation_id <= 0 { return error('Invalid conversation ID') }
	if known := tails.heads.use(conversation_id) {
		if known.id == 0 || ((at_or_before == none || at_or_before >= 0)
			&& contracts.tail_marker_hit(known.id, at_or_before or { -1 })) {
			return known.snapshot()
		}
	}
	latest := tails.peek(conversation_id)
	found := read()!
	if found.id != 0 {
		found.validate()!
		if found.head == 0 || (at_or_before != none && found.id > at_or_before) {
			return error('Invalid storage head marker')
		}
	} else if found != TailEntry{} {
		return error('Invalid empty head marker')
	}
	if (at_or_before == none || at_or_before >= 0)
		&& contracts.tail_marker_keep(latest or { -1 }, at_or_before or { -1 }) {
		tails.heads.put(conversation_id, found.snapshot(), marker_tail_capacity)
	}
	return found
}

fn (entry TailEntry) validate() ! {
	if entry.id <= 0 || entry.conversation_id <= 0 || entry.head < 0 || entry.head > entry.id {
		return error('Invalid conversation entry')
	}
}

// Validate identifiers before changing either index. A fork inherits a fixed
// historical prefix. Only a storage read or an entry of its own can establish
// its newest visible ID, and a plain entry does not establish its marker.
pub fn (mut tails ConversationTails) apply(writes []TailWrite) ! {
	for write in writes {
		match write {
			TailConversation {
				if write.id <= 0 { return error('Invalid conversation ID') }
				if parent := write.parent {
					if parent.conversation_id <= 0 || parent.at <= 0 {
						return error('Invalid fork point')
					}
				}
			}
			TailEntry { write.validate()! }
			TailUnrelated {}
		}
	}
	for write in writes {
		match write {
			TailConversation {
				if write.parent != none { continue }
				tails.ids.put(write.id, i64(0), latest_tail_capacity)
				tails.heads.put(write.id, TailEntry{}, marker_tail_capacity)
			}
			TailEntry {
				tails.ids.put(write.conversation_id, write.id, latest_tail_capacity)
				if write.head != 0 {
					tails.heads.put(write.conversation_id, write.snapshot(), marker_tail_capacity)
				}
			}
			TailUnrelated {}
		}
	}
}

// Storage has already validated the JSON tree. Copy nested containers both
// on retention and on a hit. Numeric types survive without a JSON round trip.
fn tail_snapshot(value json2.Any) json2.Any {
	match value {
		map[string]json2.Any {
			mut out := map[string]json2.Any{}
			for k, child in value { out[k] = tail_snapshot(child) }
			return out
		}
		[]json2.Any { return value.map(tail_snapshot(it)) }
		else { return value }
	}
}

fn (entry TailEntry) snapshot() TailEntry {
	if entry.fields.len == 0 { return entry }
	return TailEntry{ ...entry, fields: tail_snapshot(entry.fields).as_map() }
}
