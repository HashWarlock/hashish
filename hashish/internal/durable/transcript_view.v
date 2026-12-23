module durable

// Pi packages/durable/src/harness/transcript.ts (MIT, docs/vroom/PI-LICENSE).
// This is a client reducer for an already authorized conversation. Serialize
// the calls, but let the host service distinct read tickets concurrently.
import json2
import rand

@[params]
pub struct TranscriptViewOptions {
pub:
	page_size i64 = 50
}

// The conversation ID identifies the view, even for a history with inherited
// entries from another conversation. A before value of zero means absent.
pub struct TranscriptViewWindow {
pub:
	conversation_id i64
	conversation    map[string]json2.Any
	docs            map[string]json2.Any
	entries         []TailEntry
	before          i64
}

pub struct TranscriptViewItem {
pub:
	kind  string
	entry TailEntry
	after i64
	up_to i64
}

pub struct TranscriptViewSnapshot {
pub:
	conversation_id i64
	conversation    map[string]json2.Any
	docs            map[string]json2.Any
	items           []TranscriptViewItem
	items_revision  u64
}

// The upper display boundary is exclusive. A watch may prove there are no
// entries between last and up_to while the displayed placeholder stays put.
struct TranscriptViewGap {
	after i64
	last  i64
	up_to i64
}

pub struct TranscriptView {
	instance        string
	conversation_id i64
	page_size       i64
mut:
	started        bool
	low            i64 = -1
	tail           i64 = -1
	conversation   map[string]json2.Any
	docs           map[string]json2.Any
	entries        []TailEntry
	gaps           []TranscriptViewGap
	items_revision u64
	serial         u64
	pending        map[u64]TranscriptViewRead
	loading        map[i64]u64
}

pub fn transcript_view(conversation_id i64, options TranscriptViewOptions) !TranscriptView {
	if conversation_id < 1 || conversation_id > compaction_safe || options.page_size < 1
		|| options.page_size > compaction_safe {
		return error('Invalid transcript conversation or page size')
	}
	return TranscriptView{ instance: rand.uuid_v4(), conversation_id: conversation_id, page_size: options.page_size }
}

// Invalidate old tickets if the host resets the conversation. A dropped
// connection alone must not reset the transcript. Use resume() for that.
pub fn (mut t TranscriptView) reset() {
	t.started = false
	t.low = -1
	t.tail = -1
	t.conversation.clear()
	t.docs.clear()
	t.entries = []
	t.gaps = []
	t.pending.clear()
	t.loading.clear()
}

pub fn (t &TranscriptView) newest() ?i64 {
	if t.tail < 0 { return none }
	return t.tail
}

// No window before the first merge. Zero denotes the empty window {}.
// A positive result is the inclusive "from" of the next watch.
pub fn (t &TranscriptView) resume() ?i64 {
	if !t.started { return none }
	return t.tail + 1
}

fn transcript_view_validate(entries []TailEntry, minimum i64, maximum i64, ascending bool) ! {
	mut previous := i64(0)
	for entry in entries {
		entry.validate()!
		if entry.id < minimum || entry.id > maximum || entry.id >= compaction_safe
			|| entry.conversation_id > compaction_safe
			|| (previous > 0 && if ascending { previous >= entry.id } else { previous <= entry.id }) {
			return error('Invalid transcript entry order or bounds')
		}
		previous = entry.id
	}
}

// Merge an ascending immutable watch window. Inherited entries may come from
// a different conversation ID. The caller verifies their fork boundaries.
pub fn (mut t TranscriptView) merge(window TranscriptViewWindow) ! {
	if t.conversation_id == 0 || window.conversation_id != t.conversation_id || window.before < 0
		|| window.before >= compaction_safe {
		return error('Invalid transcript window')
	}
	transcript_view_validate(window.entries, window.before + 1, compaction_safe, true)!
	t.conversation = tail_snapshot(window.conversation).as_map()
	t.docs = tail_snapshot(window.docs).as_map()
	lo := if window.before == 0 { i64(-1) } else { window.before }
	if window.entries.len > 0 {
		t.cover(lo, window.entries.last().id, window.entries)
	} else if !t.started || lo > t.tail {
		t.cover(lo, lo, window.entries)
	}
}

// Most watch updates repeat a suffix, possibly with new entries attached.
// Find its first ID and skip the overlap without copying the entire history.
fn (t &TranscriptView) known_prefix(added []TailEntry) int {
	if added.len == 0 || t.entries.len == 0 || added[0].id > t.entries.last().id { return 0 }
	mut start := 0
	mut end := t.entries.len
	for start < end {
		mid := start + (end - start) / 2
		if t.entries[mid].id < added[0].id { start = mid + 1 } else { end = mid }
	}
	mut i := 0
	for i < added.len && i < t.entries.len - start && added[i].id == t.entries[start + i].id {
		i++
	}
	return i
}

// Retain the first copy of each immutable record, even if a later window
// dropped it or an in-flight read overlaps it. Both inputs are ordered.
fn (mut t TranscriptView) insert_entries(window []TailEntry) bool {
	known := t.known_prefix(window)
	if known == window.len { return false }
	added := window[known..]
	if t.entries.len == 0 || added.first().id > t.entries.last().id {
		for item in added { t.entries << item.snapshot() }
		return true
	}
	mut merged := []TailEntry{cap: t.entries.len + added.len}
	mut cursor := 0
	for item in added {
		for cursor < t.entries.len && t.entries[cursor].id < item.id {
			merged << t.entries[cursor]
			cursor++
		}
		if cursor == t.entries.len || t.entries[cursor].id != item.id {
			merged << item.snapshot()
		}
	}
	if merged.len == cursor { return false }
	merged << t.entries[cursor..]
	t.entries = merged
	return true
}

// Union the known range (lo, hi] with the current transcript. Track only
// actual records and gaps, never allocate a range proportional to the IDs.
fn (mut t TranscriptView) cover(lo i64, hi i64, added []TailEntry) {
	empty := t.entries.len == 0 && t.gaps.len == 0
	first := if t.entries.len > 0 { t.entries[0].id } else { t.low + 1 }
	mut changed := t.insert_entries(added)
	if !t.started || (empty && lo >= t.tail) {
		changed = changed || !t.started || (lo < 0) != (t.low < 0)
		t.started = true
		t.low = lo
		if hi > t.tail { t.tail = hi }
	} else if lo > t.tail {
		end := if added.len > 0 { added[0].id } else { lo + 1 }
		mut start := t.tail
		if t.gaps.len > 0 && t.gaps.last().last == t.tail {
			trailing := t.gaps.pop()
			start = trailing.after
		}
		t.gaps << TranscriptViewGap{start, lo, end}
		t.tail = hi
		changed = true
	} else if hi < t.low {
		t.gaps.prepend(TranscriptViewGap{hi, t.low, first})
		t.low = lo
		changed = true
	} else {
		if t.subtract(lo, hi) { changed = true }
		if lo < t.low {
			if lo < 0 { changed = true }
			t.low = lo
		}
		if hi > t.tail { t.tail = hi }
	}
	if changed { t.items_revision++ }
}

// Subtract newly covered IDs from every gap. One range can split a gap,
// remove several, or just narrow a future query across a hole in the IDs.
fn (mut t TranscriptView) subtract(lo i64, hi i64) bool {
	if hi <= lo || t.gaps.len == 0 { return false }
	mut changed := false
	mut gaps := []TranscriptViewGap{cap: t.gaps.len + 1}
	for gap in t.gaps {
		if hi <= gap.after || lo >= gap.last {
			gaps << gap
			continue
		}
		if lo > gap.after {
			mut up_to := lo + 1
			for entry in t.entries {
				if entry.id > lo {
					up_to = entry.id
					break
				}
			}
			gaps << TranscriptViewGap{gap.after, lo, up_to}
			if up_to == gap.up_to && hi >= gap.last { continue }
		}
		changed = true
		if hi < gap.last { gaps << TranscriptViewGap{hi, gap.last, gap.up_to} }
	}
	t.gaps = gaps
	return changed
}

fn (gap TranscriptViewGap) item() TranscriptViewItem {
	return TranscriptViewItem{ kind: 'gap', after: gap.after, up_to: gap.up_to }
}

// This counter is local to one reducer and changes with the visible rows.
// It lets the host skip snapshot allocation when it already has those rows.
pub fn (t &TranscriptView) item_version() ?u64 {
	if !t.started { return none }
	return t.items_revision
}

// Return detached records and metadata, including nested JSON. Compare
// items_revision to skip rendering when only the docs or watch changed.
pub fn (t &TranscriptView) snapshot() !TranscriptViewSnapshot {
	if !t.started { return error('Merge a transcript window first') }
	mut items := []TranscriptViewItem{cap: t.entries.len + t.gaps.len + 1}
	if t.low >= 0 { items << TranscriptViewItem{ kind: 'earlier' } }
	mut i := 0
	for entry in t.entries {
		for i < t.gaps.len && t.gaps[i].after < entry.id {
			items << t.gaps[i].item()
			i++
		}
		items << TranscriptViewItem{ kind: 'entry', entry: entry.snapshot() }
	}
	for gap in t.gaps[i..] { items << gap.item() }
	return TranscriptViewSnapshot{
		conversation_id: t.conversation_id
		conversation:    tail_snapshot(t.conversation).as_map()
		docs:            tail_snapshot(t.docs).as_map()
		items:           items
		items_revision:  t.items_revision
	}
}
