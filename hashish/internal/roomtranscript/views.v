module roomtranscript

// Pi committed-rows.ts and reveals.ts (MIT, docs/vroom/PI-LICENSE).
// One pair of stores per authorized conversation model. The host supplies
// immutable generation IDs for items, card sets and individual row inputs.
// Never keep a card, render callback, transcript text or plugin reference.
import hashish.internal.contracts

pub struct RowVersion {
pub:
	session string
	items   i64
	cards   i64
	detail  int
	reveal  i64
}

pub struct RowInputs {
pub:
	key  string
	deps []i64
}

pub struct RowBuild {
pub:
	id   i64
	rows []i64
}

struct Level {
mut:
	version RowVersion
	result  RowBuild
	cache   RowCache
}

pub struct SharedRows {
mut:
	session string
	levels  map[int]&Level
	serial  i64
}

fn (mut rows SharedRows) next_id() !i64 {
	next := contracts.transcript_ticket(rows.serial, 0, true)
	if next < 1 { return error('Transcript row identifiers exhausted') }
	rows.serial = next
	return next
}

// The input builder runs only on a cache miss. A different session
// discards every variant. Call clear on grant loss or model disposal.
pub fn (mut rows SharedRows) share(version RowVersion, prepare fn () []RowInputs) !RowBuild {
	slot := contracts.transcript_variant(version.detail, version.reveal)
	if slot == 0 || version.session == '' || version.items <= 0 || version.cards < 0 {
		return error('Invalid transcript row version')
	}
	if rows.session != version.session {
		rows.clear()
		rows.session = version.session
	}
	mut level := rows.levels[slot] or { &Level{} }
	last := level.version
	if contracts.transcript_build_hit(slot, level.result.id > 0, last.session == version.session,
		last.items == version.items, last.cards == version.cards, last.reveal == version.reveal) {
		return level.result
	}
	inputs := prepare()
	mut keys := map[string]bool{}
	for spec in inputs {
		if spec.key == '' || spec.key in keys { return error('Invalid transcript row key') }
		keys[spec.key] = true
	}
	// Reserve one build and an upper bound of one fresh ID per row.
	if rows.serial >= max_i64 - i64(inputs.len) {
		return error('Transcript row identifiers exhausted')
	}
	id := rows.next_id()!
	mut ids := []i64{cap: inputs.len}
	for spec in inputs {
		token := rows.next_id()!
		ids << level.cache.row(spec.key, spec.deps, fn [token] () i64 { return token })
	}
	level.cache.sweep()
	level.version = version
	level.result = RowBuild{id, ids}
	rows.levels[slot] = level
	return level.result
}

pub fn (mut rows SharedRows) clear() {
	rows.levels.clear()
	rows.session = ''
}

pub struct TextRow {
pub:
	kind     string
	key      string
	thoughts []i64
}

pub struct TextReveal {
pub:
	key    string
	origin string
}

pub struct Reveals {
mut:
	opened    map[string]bool
	handles   map[string]&TextReveal
	writers   map[string]bool
	listeners map[i64]bool
	serial    i64
	tail      string
}

// The default handle for committed history is whole. Streaming timestamps
// of zero are valid, so use none for the absence of a streaming answer.
pub fn opened_texts(rows []TextRow, streaming ?i64) []string {
	mut texts := map[string]bool{}
	if at := streaming {
		texts['a:${at}'] = true
		texts['t:${at}'] = true
	}
	if rows.len > 0 && rows.last().kind == 'activity' {
		for at in rows.last().thoughts { texts['t:${at}'] = true }
	}
	return texts.keys()
}

pub fn reveals(there []string) Reveals {
	mut view := Reveals{}
	for key in there { view.opened[key] = true }
	return view
}

pub fn (view &Reveals) kept(key string) ?&TextReveal {
	return view.handles[key] or { none }
}

pub fn (mut view Reveals) handle(key string) &TextReveal {
	start := contracts.transcript_reveal(key in view.handles, key in view.opened)
	if start == 0 { return view.handles[key] or { panic('Missing transcript handle') } }
	entry := &TextReveal{key, if start == 2 { 'now' } else { 'start' }}
	view.handles[key] = entry
	return entry
}

// A late subscription after a prepend does not animate older history.
// When the previous tail has gone, wait for a new append boundary.
pub fn (mut view Reveals) arrived(rows []TextRow) {
	previous := view.tail
	view.tail = if rows.len > 0 { rows.last().key } else { '' }
	if previous == '' || previous == view.tail { return }
	mut i := rows.len - 1
	for i >= 0 && rows[i].key != previous { i-- }
	if i < 0 { return }
	for j := i + 1; j < rows.len; j++ {
		if contracts.transcript_arrived(i, j, rows.len, rows[j].kind == 'answer') {
			view.handle(rows[j].key)
		}
	}
}

pub fn (mut view Reveals) subscribe() !i64 {
	id := contracts.transcript_ticket(view.serial, 0, true)
	if id < 1 { return error('Transcript listener identifiers exhausted') }
	view.serial = id
	view.listeners[id] = true
	return id
}

pub fn (mut view Reveals) unsubscribe(id i64) {
	view.listeners.delete(id)
}

pub fn (mut view Reveals) writing(key string, active bool) []i64 {
	match contracts.transcript_writing(key in view.writers, active) {
		1 { view.writers[key] = true }
		-1 { view.writers.delete(key) }
		else { return []i64{} }
	}
	return view.listeners.keys()
}

pub fn (view &Reveals) any_writing() bool {
	return view.writers.len > 0
}
