module roomboard

// A relay lives on one trusted workspace event loop. Clients receive
// filtered copies, never the host relay or the sender credentials.
// Pi canvas/motion.ts and live.ts. See docs/vroom/PI-LICENSE.
import hashish.internal.model { encode, field, parse_json, str_field }
import json2

const stale_ms = 10000
const relay_bytes = 4194304
const relay_count = 512

struct Budget {
mut:
	second i64 = -1
	sent   map[string]int
}

fn (mut b Budget) allow(key string, kind string, ms i64) bool {
	if kind in ['end', 'cancel'] { return true }
	second := ms / 1000
	if b.second != second {
		b.sent.clear()
		b.second = second
	}
	if key !in b.sent && b.sent.len >= 4096 { return false }
	n := b.sent[key]
	if n >= 60 { return false }
	b.sent[key] = n + 1
	return true
}

struct Packet {
	sequence   i64
	ms         i64
	scope      Scope
	generation i64
	op         int
	authorize  fn (Scope) Grant @[required]
	event      string
}

struct Channel {
mut:
	busy    bool
	last_ms i64
	next    i64
	floor   i64
	bytes   int
	budget  Budget
	packets []Packet
}

@[noinit]
pub struct Relay {
	root     string
	instance string
	address  string
	clock    fn () i64 @[required]
	state    &Channel
}

pub struct Update {
pub:
	through i64
	missed  bool
	events  []json2.Any
	drafts  []json2.Any
}

fn (b Board) active() ! {
	mut db := b.connect(false, false)!
	defer { db.close() }
	b.meta(db, false)!
}

// The clock is supplied by the trusted host and returns milliseconds.
pub fn (b Board) relay(clock fn () i64) !Relay {
	generation := b.enter(0)!
	defer { b.leave() }
	b.active() or { return error(unavailable) }
	b.finish(0, generation)!
	return Relay{b.root, b.instance, b.scope.file(), clock, &Channel{}}
}

fn (mut c Channel) trim(ms i64) {
	mut n := 0
	for p in c.packets {
		if ms - p.ms <= stale_ms && c.bytes <= relay_bytes && c.packets.len - n <= relay_count {
			break
		}
		c.bytes -= p.event.len
		c.floor = p.sequence
		n++
	}
	if n > 0 { c.packets.delete_many(0, n) }
}

fn (r Relay) begin(b Board) !i64 {
	mut c := r.state
	if c.busy || r.instance != b.instance || r.root != b.root || b.scope.file() != r.address {
		return error(unavailable)
	}
	c.busy = true
	ms := r.clock()
	if ms < c.last_ms || ms > 9007199254740991 {
		c.busy = false
		return error(unavailable)
	}
	c.last_ms = ms
	c.trim(ms)
	return ms
}

fn motion_kind(m map[string]json2.Any) !string {
	kind := str_field(m, 'kind')
	match kind {
		'cursor' {
			if m.len != 3 { return error(invalid) }
			for k in ['x', 'y'] { box_value(k, field(m, k))! }
		}
		'stroke' {
			if m.len != 4 { return error(invalid) }
			item_id(field(m, 'item'))!
			style := field(m, 'style')
			if style !is map[string]json2.Any { return error(invalid) }
			if style.as_map().len != 3 { return error(invalid) }
			for k in style_keys { look(k, field(style.as_map(), k))! }
			points := field(m, 'points')
			if points !is []json2.Any { return error(invalid) }
			coords := points.as_array()
			if coords.len > 4000 || coords.len % 2 != 0 { return error(invalid) }
			for n in coords { number(n, -1e6, 1e6)! }
		}
		'shape' {
			if m.len != 2 { return error(invalid) }
			request(1, field(m, 'item'))!
		}
		'end', 'cancel' {
			if m.len != 2 { return error(invalid) }
			item_id(field(m, 'item'))!
		}
		'transform' {
			if m.len != 2 { return error(invalid) }
			raw := field(m, 'placements')
			if raw !is []json2.Any { return error(invalid) }
			places := raw.as_array()
			if places.len == 0 || places.len > 500 { return error(invalid) }
			for p in places {
				row := p.as_map()
				if row.len != 6 { return error(invalid) }
				item_id(field(row, 'item'))!
				box(row)!
			}
		}
		else { return error(invalid) }
	}
	return kind
}

// Delivery is best effort. End/cancel bypass the rate limit, never the
// permission checks. A reopened handle shares the caller's existing budget.
pub fn (r Relay) send(b Board, input json2.Any) !bool {
	if input !is map[string]json2.Any { return error(invalid) }
	mut m := input.as_map().clone()
	kind := motion_kind(m)!
	op := if kind == 'cursor' { 0 } else { 1 }
	ms := r.begin(b)!
	mut c := r.state
	defer { c.busy = false }
	generation := b.enter(op)!
	defer { b.leave() }
	b.active() or { return error(unavailable) }
	author := b.scope.author()
	m['who'] = parse_json(author)!
	event := encode(m)
	if event.len > 524288 || c.next >= 9007199254740991 { return error(unavailable) }
	b.finish(op, generation)!
	if !c.budget.allow(author, kind, ms) { return false }
	c.next++
	c.bytes += event.len
	c.packets << Packet{c.next, ms, b.scope, generation, op, b.authorize, event}
	c.trim(ms)
	return true
}

struct Draft {
mut:
	who     json2.Any
	cursor  json2.Any
	shapes  map[string]json2.Any
	strokes map[string]json2.Any
	at      i64
}

fn (mut d Draft) hear(m map[string]json2.Any, ms i64) {
	item := field(m, 'item')
	match str_field(m, 'kind') {
		'cursor' { d.cursor = [field(m, 'x'), field(m, 'y')] }
		'stroke' {
			key := item.str()
			mut points := []json2.Any{}
			if before := d.strokes[key] {
				points = field(before.as_map(), 'points').as_array().clone()
			}
			extra := field(m, 'points').as_array()
			for v in extra { points << v }
			if points.len > 4000 { points = points[points.len - 4000..].clone() }
			d.strokes[key] = {
				'style':  field(m, 'style')
				'points': points
			}
			if extra.len >= 2 { d.cursor = extra[extra.len - 2..].clone() }
		}
		'shape' {
			shape := item.as_map()
			d.shapes[str_field(shape, 'id')] = item
			d.cursor = [field(shape, 'x'), field(shape, 'y')]
		}
		'end', 'cancel' {
			d.strokes.delete(item.str())
			d.shapes.delete(item.str())
		}
		else { return }
	}
	d.who = field(m, 'who')
	d.at = ms
}

fn (d Draft) view() json2.Any {
	return {
		'who':     d.who
		'cursor':  d.cursor
		'strokes': d.strokes
		'shapes':  d.shapes
		'at':      d.at
	}
}

// A snapshot of recent drafts and the events newer than after. Recompute
// from the bounded window so an expired or withdrawn grant leaves no draft.
pub fn (r Relay) poll(b Board, after i64) !Update {
	r.begin(b)!
	mut c := r.state
	defer { c.busy = false }
	generation := b.enter(0)!
	defer { b.leave() }
	if after < 0 || after > c.next { return error(invalid) }
	b.active() or { return error(unavailable) }
	mut events := []json2.Any{}
	mut heard := map[string]Draft{}
	for p in c.packets {
		grant := p.authorize(p.scope)
		if grant.generation != p.generation || !can_use(p.scope, grant, p.op) { continue }
		value := parse_json(p.event) or { return error(unavailable) }
		msg := value.as_map()
		if p.sequence > after { events << value }
		if str_field(msg, 'kind') == 'transform' { continue }
		key := p.scope.author()
		mut d := heard[key] or { Draft{ cursor: json2.Any(json2.null) } }
		d.hear(msg, p.ms)
		heard[key] = d
	}
	mut drafts := []json2.Any{}
	for _, draft in heard { drafts << draft.view() }
	b.active() or { return error(unavailable) }
	b.finish(0, generation)!
	return Update{c.next, after < c.floor, events, drafts}
}
