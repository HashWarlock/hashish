module roomdebug

// A single view over one conversation. Keep summaries only. Never retain
// raw documents, entries, prompts or a handle from an earlier session.
import hashish.internal.model { field }
import json2
import sync

const history_limit = 4096

// Keep the V numeric variants in the trace. A JSON round trip would
// turn an integral cost or a small ID into a different sum-type variant.
fn detached(value json2.Any) json2.Any {
	match value {
		map[string]json2.Any {
			mut detached_map := map[string]json2.Any{}
			for k, v in value { detached_map[k] = detached(v) }
			return detached_map
		}
		[]json2.Any { return value.map(detached(it)) }
		else { return value }
	}
}

struct History {
	rows []json2.Any
	more bool
}

fn (known History) merge(page json2.Any, earlier bool) !History {
	data := page.as_map()
	fresh := list(data, 'steps')!
	mut merged := []json2.Any{cap: known.rows.len + fresh.len}
	mut more := field(data, 'more').bool()
	if earlier {
		for row in fresh { merged << row }
		for row in known.rows { merged << row }
	} else {
		// Pi's merged() replaces the overlap, preserving the "more"
		// flag at the oldest edge of the already loaded range.
		if known.rows.len > 0 { more = known.more }
		from := if fresh.len == 0 {
			i64(9007199254740992)
		} else {
			integer(field(fresh[0].as_map(), 'entry'))!
		}
		for row in known.rows {
			if integer(field(row.as_map(), 'entry'))! < from { merged << row }
		}
		for row in fresh { merged << row }
	}
	if merged.len > history_limit { return error(unavailable) }
	return History{merged, more}
}

fn (known History) load(reader Reader, earlier bool) !History {
	if earlier {
		if !known.more || known.rows.len == 0 { return error(unavailable) }
		before := integer(field(known.rows[0].as_map(), 'entry'))!
		return known.merge(reader.steps(before, 200)!, true)!
	}
	after := if known.rows.len > 0 {
		integer(field(known.rows.last().as_map(), 'entry'))!
	} else {
		i64(0)
	}
	return known.merge(reader.newest_since(after)!, false)!
}

@[heap; noinit]
pub struct Timeline {
	reader Reader
mut:
	gate    sync.Mutex
	history History
	busy    bool
	closed  bool
}

pub fn (r Reader) timeline() &Timeline {
	return &Timeline{ reader: r }
}

pub fn (mut t Timeline) close() {
	t.gate.lock()
	defer { t.gate.unlock() }
	t.closed = true
	t.history = History{}
}

// Durable allows one read per session at a time. Never hold the view
// lock over an authorization callback. A close can cancel a pending read.
fn (mut t Timeline) update(earlier bool) !json2.Any {
	t.gate.lock()
	if t.closed || t.busy || (earlier && !t.history.more) {
		t.gate.unlock()
		return error(unavailable)
	}
	t.busy = true
	known := t.history
	t.gate.unlock()
	mut accepted := false
	defer {
		t.gate.lock()
		t.busy = false
		if !accepted { t.history = History{} }
		t.gate.unlock()
	}
	next := known.load(t.reader, earlier)!
	// Validate ordering before storing anything. Return a detached
	// projection so no caller can mutate summaries used by the next read.
	trace := trace_of(next.rows)!
	result := json2.Any({
		'trace': detached(trace)
		'more':  json2.Any(next.more)
	})
	live := t.reader.active()
	t.gate.lock()
	if !live || t.closed {
		t.gate.unlock()
		return error(unavailable)
	}
	t.history = next
	accepted = true
	t.gate.unlock()
	return result
}

pub fn (mut t Timeline) refresh() !json2.Any { return t.update(false)! }

pub fn (mut t Timeline) earlier() !json2.Any { return t.update(true)! }
