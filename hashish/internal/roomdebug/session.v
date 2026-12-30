module roomdebug

// Pi SessionDebug (plugins/debug/session-debug.ts and loads.ts).
// Each reader is bound to one conversation in one open Durable session.
// A restart requires a new handle. Responses contain detached values only.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { encode, field }
import hashish.internal.roomplugins
import json2
import sync

const unavailable = 'Session info unavailable'

@[noinit]
pub struct Reader {
	session durable.ConversationSession
	room    i64
}

pub fn open(session durable.ConversationSession, room i64) !Reader {
	if room < 1 || !session.info_active(room) { return error(unavailable) }
	return Reader{session, room}
}

pub fn (r Reader) active() bool { return r.session.info_active(r.room) }

fn (r Reader) deliver(value json2.Any) !json2.Any {
	if !r.active() { return error(unavailable) }
	return value
}

pub fn (r Reader) steps(before i64, limit int) !json2.Any {
	page := r.session.info_entries(r.room, before, limit, 0)!
	data := page.as_map()
	mut steps := []json2.Any{}
	for entry in field(data, 'items').as_array() { steps << step_of(entry)! }
	return r.deliver({
		'steps': json2.Any(steps)
		'more':  field(data, 'more')
	})!
}

pub fn (r Reader) entry(id i64) !json2.Any {
	if id < 1 { return error(unavailable) }
	record := r.session.info_entries(r.room, 0, 1, id)!
	return r.deliver(roomplugins.debug_record(encode(record))!)!
}

pub fn (r Reader) conversation() !json2.Any {
	data := r.session.info_conversation(r.room)!
	return r.deliver(detail(data.as_map())!)!
}

pub fn (r Reader) inspect() !json2.Any {
	data := r.session.info_activity(r.room)!
	return r.deliver(roomplugins.debug_record(encode(data))!)!
}

pub fn (r Reader) tasks() ![]json2.Any {
	return field(r.inspect()!.as_map(), 'tasks').as_array()
}

pub fn (r Reader) overview() !json2.Any {
	data := r.inspect()!.as_map()
	return r.deliver({
		'conversation': json2.Any(r.room)
		'tasks':        field(data, 'tasks').as_array().len
		'submissions':  field(data, 'submissions').as_array().len
		'usage':        field(data, 'usage')
	})!
}

// Load through the last seen ID, including the overlapping page. Do not
// skip a burst larger than one page. Limit the number of held rows.
pub fn (r Reader) newest_since(after i64) !json2.Any {
	if after < 0 || after > 9007199254740991 { return error(unavailable) }
	mut pages := [][]json2.Any{}
	mut before := i64(0)
	mut more := false
	mut count := 0
	for {
		page := r.steps(before, 200)!.as_map()
		rows := field(page, 'steps').as_array()
		count += rows.len
		if count > history_limit { return error(unavailable) }
		pages << rows
		more = field(page, 'more').bool()
		if rows.len == 0 { break }
		oldest := field(rows[0].as_map(), 'entry').i64()
		if !contracts.info_earlier(after, oldest, more) { break }
		if before > 0 && oldest >= before { return error(unavailable) }
		before = oldest
	}
	mut all := []json2.Any{cap: count}
	// []json2.Any itself belongs to the sum type. Append each row
	// explicitly so a page cannot become one nested array.
	for page in pages.reverse() {
		for item in page { all << item }
	}
	return r.deliver({
		'steps': json2.Any(all)
		'more':  more
	})!
}

pub fn (r Reader) trace(before i64, limit int) !json2.Any {
	page := r.steps(before, limit)!
	return r.deliver(trace_of(field(page.as_map(), 'steps').as_array())!)!
}

// An entry is fetched only on Show. Hide and a new selection both
// invalidate in-flight replies. No copy of the entry is cached here.
@[heap]
pub struct EntryPanel {
	reader Reader
	gate   &sync.Mutex = sync.new_mutex()
mut:
	selected   i64
	shown      bool
	generation u64
}

pub fn (r Reader) panel() &EntryPanel { return &EntryPanel{ reader: r } }

pub fn (mut p EntryPanel) select_entry(id i64) ! {
	// Reserve the generation before any callback. Even an authorization
	// check can yield while a second selection or a hide arrives.
	p.gate.lock()
	p.generation++
	generation := p.generation
	p.selected = 0
	p.shown = false
	p.gate.unlock()
	allowed := p.reader.active()
	p.gate.lock()
	defer { p.gate.unlock() }
	if generation != p.generation || id > 9007199254740991 || contracts.info_disclosure(allowed, id > 0, false, false, true) != 1 {
		return error(unavailable)
	}
	p.selected = id
}

pub fn (mut p EntryPanel) hide() {
	p.gate.lock()
	defer { p.gate.unlock() }
	p.generation++
	p.shown = false
}

pub fn (mut p EntryPanel) show() !json2.Any {
	p.gate.lock()
	p.generation++
	generation := p.generation
	id := p.selected
	p.shown = false
	p.gate.unlock()
	allowed := p.reader.active()
	p.gate.lock()
	if generation != p.generation || contracts.info_disclosure(allowed, id > 0, true, false, true) != 2 {
		p.gate.unlock()
		return error(unavailable)
	}
	p.shown = true
	p.gate.unlock()
	value := p.reader.entry(id) or {
		p.gate.lock()
		if generation == p.generation { p.shown = false }
		p.gate.unlock()
		return error(unavailable)
	}
	live := p.reader.active()
	p.gate.lock()
	defer { p.gate.unlock() }
	if contracts.info_disclosure(live, id == p.selected, p.shown, true, generation == p.generation) != 3 {
		if generation == p.generation { p.shown = false }
		return error(unavailable)
	}
	return value
}

pub struct Refresh {
mut:
	changed bool
	at      i64
}

pub fn (mut r Refresh) notify(now_ms i64) ! {
	if now_ms < 0 { return error(unavailable) }
	r.changed = true
	r.at = now_ms
}

pub fn (mut r Refresh) due(now_ms i64, manual bool) bool {
	if now_ms < 0 || !contracts.info_refresh(manual, r.changed, now_ms - r.at) { return false }
	if !manual || now_ms - r.at >= 600 { r.changed = false }
	return true
}
