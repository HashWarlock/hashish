module pluginworker

// Persistent, single-plugin V worker. See docs/vroom/workers.md and the
// pinned Chord child and control protocol in docs/vroom/worker-api.json.
import crypto.rand as cryptorand
import encoding.utf8
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.extensions
import hashish.internal.model { digest, encode, plan_id, strings_any, valid_digest, valid_principal }
import hashish.internal.nativeprocess
import hashish.internal.roomfs
import json2
import os
import sync
import time

const unavailable = 'Private Vroom plugin unavailable'

// Selected by the trusted embedding host. No paths, arguments, environment
// variables, credentials or scripts can be supplied by a room or model.
pub struct Spec {
pub:
	name       string
	digest     string
	members    []string
	timeout_ms int = 5000
}

// The order of the declared members is part of the protocol and grant.
pub fn binding(principal string, product string, room string, plugin Spec) !string {
	if !valid_principal(principal) || !roomfs.valid_product(product) || !roomfs.valid_room(room) {
		return error(unavailable)
	}
	validate_spec(plugin)!
	return digest(json2.Any({
		'protocol':  json2.Any('hashish.vroom.worker.1')
		'principal': principal
		'product':   product
		'room':      room
		'name':      plugin.name
		'digest':    plugin.digest
		'members':   strings_any(plugin.members)
		'timeout':   plugin.timeout_ms
	}))
}

fn validate_spec(plugin Spec) ! {
	if !plugin.name.starts_with('ext.') || !plan_id(plugin.name[4..])
		|| !valid_digest(plugin.digest) || plugin.timeout_ms !in 1 .. 30001
		|| plugin.members.len !in 1 .. 33 {
		return error(unavailable)
	}
	mut seen := map[string]bool{}
	for member in plugin.members {
		if !plan_id(member) || member in seen { return error(unavailable) }
		seen[member] = true
	}
}

struct Grant {
	principal string
	product   string
	room      string
	plugin    Spec
	binding   string
	expiry    fn (string, string, string, string, string, string) i64 @[required]
}

fn (g Grant) lease(member string) i64 {
	use := g.expiry(g.principal, g.product, g.room, g.plugin.name, g.binding, '')
	mut permit := i64(0)
	if member != '' && use > time.now().unix() {
		permit = g.expiry(g.principal, g.product, g.room, g.plugin.name, g.binding, member)
	}
	return contracts.plugin_lease(time.now().unix(), use, permit, member != '')
}

@[noinit]
pub struct Worker {
	session &Session
}

// Only the current lease owner touches the process, slot and address.
// A concurrent or reentrant close marks the lease closed immediately.
struct Session {
	grant Grant
	base  ?extensions.WorkerBase
	clock time.StopWatch
mut:
	gate    &sync.Mutex = sync.new_mutex()
	busy    bool
	closed  bool
	child   &nativeprocess.RoomProcess
	address ?chord.WorkerLock
	slot    chord.WorkerSlot
}

// expiry is supplied by the host and returns the exclusive Unix deadline
// for the registered plugin (empty member) or one of its named actions.
pub fn start(root string, principal string, product string, room string, spec Spec,
	expiry fn (string, string, string, string, string, string) i64) !Worker {
	return open_worker(root, principal, product, room, spec, expiry, none)!
}

fn open_worker(root string, principal string, product string, room string, spec Spec,
	expiry fn (string, string, string, string, string, string) i64, base ?extensions.WorkerBase) !Worker {
	if !os.is_abs_path(root) { return error(unavailable) }
	plugin := Spec{ ...spec, members: spec.members.clone() }
	key := binding(principal, product, room, plugin)!
	grant := Grant{principal, product, room, plugin, key, expiry}
	started := time.now().unix()
	lease := grant.lease('')
	if !contracts.plugin_publish(started, time.now().unix(), lease, lease, false) {
		return error(unavailable)
	}
	owner := chord.lock_worker(root, product, room, 'plugin:' + plugin.name, principal) or {
		return error(unavailable)
	}
	return start_child(grant, base, owner, started, lease)!
}

// A direct worker owns its address. A rolling host owns the same exclusive
// lock across both the old and staged children, including failed starts.
fn release_address(owner ?chord.WorkerLock) {
	if value := owner {
		mut address := value
		address.release()
	}
}

fn start_child(grant Grant, base ?extensions.WorkerBase, owner ?chord.WorkerLock,
	started i64, lease i64) !Worker {
	if !contracts.plugin_publish(started, time.now().unix(), lease, lease, false) {
		release_address(owner)
		return error(unavailable)
	}
	child := launch(grant.plugin, base) or {
		release_address(owner)
		return error(unavailable)
	}
	mut s := &Session{
		grant:   grant
		base:    base
		child:   child
		address: owner
		clock:   time.new_stopwatch()
		busy:    true
	}
	s.handshake(started, lease) or {
		s.finish(false)
		return error(unavailable)
	}
	if !s.finish(true) { return error(unavailable) }
	return Worker{s}
}

fn (mut s Session) handshake(started i64, lease i64) ! {
	spec := s.grant.plugin
	s.slot.advance(chord.WorkerEvent{
		kind:        .start
		incarnation: 1
		scripts:     [chord.WorkerScript{ name: spec.name, digest: spec.digest, dir: spec.name }]
	})!
	ticket := cryptorand.bytes(16)!.hex()
	line := encode(chord.envelope({
		'kind':     json2.Any('start')
		'protocol': 'hashish.vroom.worker.1'
		'id':       ticket
		'plugin':   spec.name
	})) + '\n'
	s.exchange(line, ticket, '', started, lease)!
}

fn (mut s Session) current() bool {
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.busy && !s.closed
}

fn (mut s Session) acquire(listed bool, bytes int) bool {
	s.gate.lock()
	defer { s.gate.unlock() }
	if !contracts.plugin_take(s.closed, s.busy, listed, bytes) { return false }
	s.busy = true
	return true
}

// One correlated request, with no automatic retries on ambiguous failure.
// Strings are data. They are never evaluated or interpreted as commands.
pub fn (worker Worker) call(member string, value string) !string {
	mut s := worker.session
	if member.len > 48 || value.len > 2048 || !utf8.validate_str(value)
		|| value.contains_u8(0) {
		return error(unavailable)
	}
	ticket := cryptorand.bytes(16)!.hex()
	line := encode(json2.Any({
		'id':     json2.Any(ticket)
		'method': member
		'value':  value
	})) + '\n'
	if !s.acquire(member in s.grant.plugin.members, line.len) { return error(unavailable) }
	started := time.now().unix()
	lease := s.grant.lease(member)
	answer := s.exchange(line, ticket, member, started, lease) or {
		s.finish(false)
		return error(unavailable)
	}
	if !s.finish(true) { return error(unavailable) }
	return answer
}

// Final publication and a racing close share one linearization point.
fn (mut s Session) finish(ok bool) bool {
	s.gate.lock()
	action := contracts.plugin_release(s.closed, s.busy, true, !ok)
	s.busy = false
	if action == 2 { s.closed = true }
	s.gate.unlock()
	if action == 2 { s.release(ok) }
	return ok && action == 0
}

pub fn (worker Worker) close() {
	mut s := worker.session
	s.gate.lock()
	action := contracts.plugin_release(s.closed, s.busy, false, false)
	s.closed = true
	s.gate.unlock()
	if action == 2 { s.release(true) }
}
