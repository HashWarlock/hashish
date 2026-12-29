module roomports

// A host owns one table for a signed-in owner and machine. The host
// supplies the authenticated actor on each call. Route IDs confer no access.
import crypto.rand
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import sync
import time

const unavailable = 'Private forward unavailable'

pub struct Scope {
pub:
	owner   string
	product string
	room    string
	machine string
}

pub struct Grant {
pub:
	member     bool
	active     bool
	approved   bool
	generation i64
	expires_ms i64
}

pub struct Forward {
pub:
	id    string
	port  int
	name  string
	route string
}

struct Entry {
	row    Forward
	issued i64
	grant  Grant
}

@[noinit]
pub struct Directory {
	state &State
}

struct State {
	scope Scope
	ports []int
	check fn (Scope, int) Grant @[required]
	wall  fn () i64             @[required]
mut:
	lock   sync.Mutex
	closed bool
	rows   map[int]Entry
}

pub fn create(scope Scope, ports []int, check fn (Scope, int) Grant) !Directory {
	return with_clock(scope, ports, check, fn () i64 { return time.now().unix_milli() })!
}

fn with_clock(scope Scope, ports []int, check fn (Scope, int) Grant, wall fn () i64) !Directory {
	if !model.valid_principal(scope.owner) || !roomfs.valid_product(scope.product)
		|| !roomfs.valid_room(scope.room) || !roomfs.valid_product(scope.machine)
		|| ports.len !in 1 .. 65 || ports.any(it < 1 || it > 65535) {
		return error(unavailable)
	}
	return Directory{&State{ scope: scope, ports: ports.clone(), check: check, wall: wall }}
}

fn (e Entry) live(g Grant, now i64) bool {
	return contracts.facet_grant(g.member, g.active, g.approved, e.issued, now,
		e.grant.generation, g.generation, e.grant.expires_ms, g.expires_ms)
}

// V strings count bytes. The upstream name limit counts UTF-16 units.
fn units(name string) int {
	if name.len > 160 || !utf8.validate_str(name) { return -1 }
	mut count := 0
	for r in name.runes() {
		count += if r > 0xffff { 2 } else { 1 }
	}
	return count
}

pub fn (d Directory) open(actor string, port int, name ?string) !Forward {
	mut s := d.state
	if actor != s.scope.owner || port !in s.ports { return error(unavailable) }
	label := name or { '' }
	start := s.wall()
	g := s.check(s.scope, port)
	mut e := Entry{ issued: start, grant: g }
	id := rand.bytes(12)!.hex()
	s.lock.lock()
	defer { s.lock.unlock() }
	now := s.wall()
	if !contracts.port_openable(actor == s.scope.owner, port in s.ports, e.live(g, now), port,
		units(label), !label.bytes().any(it < 32 || it == 127)) {
		return error(unavailable)
	}
	old := s.rows[port] or { Entry{} }
	mode := contracts.port_change(old.row.id != '', old.live(g, now), old.grant.generation == g.generation, s.closed)
	if mode == 0 { return error(unavailable) }
	key := if mode == 1 { old.row.id } else { id }
	title := name or { if mode == 1 { old.row.name } else { '' } }
	row := Forward{key, port, title, '/_vroom/ports/' + key}
	e = Entry{row, start, g}
	s.rows[port] = e
	return row
}

fn (d Directory) snapshot(actor string) ![]Entry {
	mut s := d.state
	s.lock.lock()
	defer { s.lock.unlock() }
	if s.closed || actor != s.scope.owner { return error(unavailable) }
	return s.rows.values()
}

// No host callbacks or socket operations under the table lock. A close or
// shutdown can win while a lookup is outstanding. Old IDs never close new rows.
fn (d Directory) admitted(actor string, e Entry, get bool, valid bool) bool {
	mut s := d.state
	if actor != s.scope.owner || !get || !valid { return false }
	g := s.check(s.scope, e.row.port)
	s.lock.lock()
	defer { s.lock.unlock() }
	current := s.rows[e.row.port] or { return false }
	same := current.row.id == e.row.id
	now := s.wall()
	live := e.live(g, now) && current.live(g, now)
	if same && !current.live(g, now) { s.rows.delete(e.row.port) }
	return contracts.port_deliver(actor == s.scope.owner, get, same, live, s.closed, valid)
}

pub fn (d Directory) list(actor string) ![]Forward {
	mut rows := []Forward{}
	for entry in d.snapshot(actor)! {
		if d.admitted(actor, entry, true, true) { rows << entry.row }
	}
	rows.sort(a.port < b.port)
	return rows
}

// Locally removing an owner's own forward remains safe after revocation.
pub fn (d Directory) close(actor string, id string) !bool {
	mut s := d.state
	s.lock.lock()
	defer { s.lock.unlock() }
	if s.closed || actor != s.scope.owner { return error(unavailable) }
	for port, entry in s.rows {
		if entry.row.id == id {
			s.rows.delete(port)
			return true
		}
	}
	return false
}

pub fn (d Directory) shutdown() {
	mut s := d.state
	s.lock.lock()
	defer { s.lock.unlock() }
	s.closed = true
	s.rows.clear()
}
