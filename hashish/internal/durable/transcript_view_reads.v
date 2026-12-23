module durable

// A zero token means no page is needed. A nonzero token with start=false
// joins the pending page. Bounds are inclusive. Descending reads have no
// minimum and retrieve the earlier page backwards.
pub struct TranscriptViewRead {
	// Scope the serial to its originating view, even across reader changes
	// in the same room. Callers keep this ticket in memory.
	instance string @[skip]
pub:
	token        u64
	start        bool
	ascending    bool
	min_entry_id i64
	max_entry_id i64
	limit        i64
}

pub fn (mut t TranscriptView) load_earlier() !TranscriptViewRead {
	if !t.started { return error('Merge a transcript window first') }
	if t.low < 0 { return TranscriptViewRead{} }
	return t.request_page(-1, t.low)!
}

// A stale placeholder follows the first gap still missing an ID from its
// original query, even after the gap shrinks, widens or splits.
pub fn (mut t TranscriptView) fill_gap(after i64, up_to i64) !TranscriptViewRead {
	if !t.started { return error('Merge a transcript window first') }
	if after < 1 || up_to <= after || up_to > compaction_safe {
		return error('Invalid transcript gap')
	}
	for gap in t.gaps {
		if after < gap.last && gap.after < up_to - 1 && after < up_to - 1 {
			return t.request_page(gap.after, gap.last)!
		}
	}
	return TranscriptViewRead{}
}

fn (mut t TranscriptView) request_page(after i64, last i64) !TranscriptViewRead {
	if token := t.loading[after] {
		return TranscriptViewRead{ ...t.pending[token], start: false }
	}
	if t.serial == max_u64 { return error('Transcript read counter exhausted') }
	t.serial++
	query := TranscriptViewRead{
		instance:     t.instance
		token:        t.serial
		start:        true
		ascending:    after >= 0
		min_entry_id: after + 1
		max_entry_id: last
		limit:        t.page_size
	}
	t.pending[query.token] = query
	t.loading[after] = query.token
	return query
}

// Settle each request exactly once. Release the slot even on cancellation,
// loader failure or rejection of an invalid page. Older tokens never resolve
// a newer request with the same start.
fn (mut t TranscriptView) release_page(ticket TranscriptViewRead) !TranscriptViewRead {
	token := ticket.token
	query := t.pending[token] or { return error('Stale transcript read') }
	if query != ticket || ticket.instance == '' || ticket.instance != t.instance {
		return error('Transcript read belongs to another request')
	}
	t.pending.delete(token)
	t.loading.delete(query.min_entry_id - 1)
	return query
}

pub fn (mut t TranscriptView) fail_page(ticket TranscriptViewRead) ! {
	t.release_page(ticket)!
}

// The page belongs to the request captured when the loader started. A newer
// watch may already cover part or all of it. An empty page exhausts the
// range even when the server included a continuation cursor.
pub fn (mut t TranscriptView) accept_page(ticket TranscriptViewRead, entries []TailEntry, more bool) ! {
	query := t.release_page(ticket)!
	if entries.len > query.limit { return error('Transcript page exceeds requested limit') }
	transcript_view_validate(entries, query.min_entry_id, query.max_entry_id, query.ascending)!
	if query.ascending {
		hi := if more && entries.len > 0 { entries.last().id } else { query.max_entry_id }
		t.cover(query.min_entry_id - 1, hi, entries)
	} else {
		lo := if more && entries.len > 0 { entries.last().id - 1 } else { i64(-1) }
		t.cover(lo, query.max_entry_id, entries.reverse())
	}
}
