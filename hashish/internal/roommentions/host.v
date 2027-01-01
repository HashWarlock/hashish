module roommentions

// Only the signed-in host constructs these bindings. The wire carries
// message parts, never sender identity, plugin registrations or grants.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.security
import json2
import time

const denied = 'forbidden'
const invalid = 'invalid'
const released = 'released'
const failed = 'mention unavailable'
const party = 'pi.mentions.party'

pub struct Scope {
pub:
	product      string
	room         string
	principal    string
	session      string
	conversation i64 = 1
}

pub struct Grant {
pub:
	kind       string
	person     string
	name       string
	member     bool
	send       bool
	generation i64
	expires_ms i64
}

pub struct Request {
pub:
	scope   Scope
	kind    string
	subject json2.Any
}

// A host validates the type's schema before providing public identifiers.
// Only readable subjects with a positive access revision can be expanded.
pub struct Subject {
pub:
	known      bool
	valid      bool
	readable   bool
	generation i64
	ids        map[string]string
	tools      bool
}

pub struct Location {
pub:
	machine string
	folder  string
}

pub struct Tools {
pub:
	location    Location
	environment string
}

pub struct Control {
	timer      time.StopWatch
	timeout_ms int
	stop       chan bool
	done       chan bool
	cancelled  fn () bool = never
}

pub fn (c Control) stopped() bool {
	return c.stop.len > 0 || c.done.len > 0 || c.cancelled()
		|| c.timer.elapsed().milliseconds() >= c.timeout_ms
}

pub struct Read {
pub:
	request    Request
	generation i64
	bytes      int
	lines      int = 2000
	images     int = 1
	tools      Tools
	control    Control
}

pub struct Expansion {
pub:
	content     []json2.Any
	attributes  map[string]string
	cut         string
	unavailable bool
}

pub struct Rewrite {
pub:
	scope   Scope
	text    string
	parts   []json2.Any
	control Control
}

// authorize and resolve are local, synchronous policy lookups. Read and
// rewrite run under one deadline. Hosts must observe control.stopped().
// Reports are fixed event names, never exception strings or subjects.
pub struct Host {
pub:
	authorize   fn (Scope) Grant     @[required]
	resolve     fn (Request) Subject @[required]
	read        fn (Read) !Expansion @[required]
	rewrite     ?fn (Rewrite) ![]json2.Any
	location    ?fn (Scope) !Location
	environment ?fn (Location) !string
	report      ?fn (string, int)
}

fn (h Host) emit(name string, count int) {
	if count > 0 {
		if report := h.report { report('pi.mentions.' + name, count) }
	}
}

fn safe(value json2.Any) bool {
	return security.outcome_matches('noCredentials', json2.Any(json2.null), value)
}

fn clean(text string) bool {
	if !utf8.validate_str(text) || text.bytes().any(it == 127 || (it < 32 && it !in [
		9,
		10,
		13,
	]))
		|| !safe(text) {
		return false
	}
	if text.trim_space().starts_with('{') || text.trim_space().starts_with('[') {
		obj := model.parse_json(text) or { return true }
		return safe(obj)
	}
	return true
}

fn word(text string, max_bytes int) bool {
	return text.len >= 1 && text.len <= max_bytes && !text.bytes().any(it < 32) && clean(text)
}

fn (s Scope) valid() bool {
	return roomfs.valid_product(s.product) && roomfs.valid_room(s.room)
		&& model.valid_digest(s.principal) && word(s.session, 256)
		&& s.conversation in 1 .. 9007199254740992
}

fn (g Grant) active() bool {
	return contracts.mention_admit(g.kind == 'person', g.member, g.send, g.generation,
		g.expires_ms, time.now().unix_milli()) && word(g.person, 256) && word(g.name, 1024)
}

fn (h Host) grant(s Scope) !Grant {
	g := h.authorize(s)
	if !g.active() { return error(denied) }
	return g
}

fn (h Host) verify(s Scope, g Grant, cancelled bool, closed bool) ! {
	next := h.authorize(s)
	if !contracts.mention_release(g.active(), next.active(), g.person == next.person
		&& g.name == next.name, g.generation, next.generation, cancelled, closed) {
		return error(denied)
	}
}

fn (h Host) tools_at(scope Scope) !Tools {
	locate := h.location or { return error(failed) }
	environment := h.environment or { return error(failed) }
	location := locate(scope)!
	return Tools{location, environment(location)!}
}

fn (h Host) lookup(r Request) !Subject {
	if r.kind == party {
		if r.subject !is map[string]json2.Any { return error(invalid) }
		obj := r.subject.as_map()
		kind := model.str_field(obj, 'kind')
		key := if kind == 'person' { 'person' } else { 'session' }
		id := model.str_field(obj, key)
		if kind !in ['person', 'agent'] || obj.len != 2 || !word(id, 256) { return error(invalid) }
		return Subject{
			known:      true
			valid:      true
			readable:   true
			generation: 1
			ids:        {
				key: id
			}
		}
	}
	res := h.resolve(r)
	if !res.known { return Subject{} }
	if !res.valid || !safe(r.subject) || model.encode(r.subject).len > 16384
		|| !attributes_ok(res.ids) || (res.readable && res.generation <= 0) {
		return error(invalid)
	}
	return res
}

fn (h Host) expand(r Read) !Expansion {
	if r.request.kind == party {
		session := model.str_field(r.request.subject.as_map(), 'session')
		if session == '' { return Expansion{} }
		return Expansion{
			content: [block(if session == r.request.scope.session {
				"You: this session's agent."
			} else {
				"Another session's agent."
			})]
		}
	}
	return h.read(r)!
}
