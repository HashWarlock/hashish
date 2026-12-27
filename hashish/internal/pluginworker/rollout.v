module pluginworker

// Adaptation of Roam's deliveryOf and AppliedPlugins. A server-owned
// group holds one installed V plugin for up to eight named Vrooms.
// See docs/vroom/PI-LICENSE.
import hashish.internal.chord
import hashish.internal.contracts
import os
import sync
import time

@[noinit]
pub struct Host {
	state &HostState
}

struct Version {
	base Base
mut:
	workers []Worker
}

fn (v Version) retire() {
	for worker in v.workers { worker.close() }
	v.base.close() or {}
}

struct HostState {
	scratch   string
	principal string
	product   string
	rooms     []string
	name      string
	source    string
	expiry    fn (string, string, string, string, string, string) i64 @[required]
	gate      &sync.Mutex = sync.new_mutex()
mut:
	addresses []chord.WorkerLock
	active    ?Version
	revision  int
	busy      []bool
	live      int
	updating  bool
	closed    bool
	released  bool
}

pub fn open_host(root string, scratch string, principal string, product string, rooms []string,
	policy OriginPolicy, spec Spec, expiry fn (string, string, string, string, string, string) i64) !Host {
	if !os.is_abs_path(root) || !os.is_abs_path(scratch) || rooms.len !in 1 .. 9 || !policy.admits() {
		return error(unavailable)
	}
	mut s := &HostState{
		scratch:   scratch
		principal: principal
		product:   product
		rooms:     rooms.clone()
		name:      spec.name
		source:    policy.source
		expiry:    expiry
		busy:      []bool{len: rooms.len}
	}
	// Authorize the whole set before creating even the first lock file.
	for i, room in s.rooms {
		if s.rooms.index(room) != i { return error(unavailable) }
		s.authorize(room, spec)!
	}
	host := Host{s}
	for room in s.rooms {
		address := chord.lock_worker(root, product, room, 'plugin:' + spec.name, principal) or {
			host.close()
			return error(unavailable)
		}
		s.addresses << address
	}
	host.apply(0, spec) or {
		host.close()
		return error(unavailable)
	}
	return host
}

// Neither host callbacks nor process operations can run under the gate.
// A callback may reenter close. It cannot revive a retired host.
fn (s &HostState) open() bool {
	s.gate.lock()
	defer { s.gate.unlock() }
	return !s.closed
}

fn (s &HostState) authorize(room string, spec Spec) !(Grant, i64) {
	key := scoped_binding(s.source, s.principal, s.product, room, spec)!
	guard := fn [s] (user string, product string, id string, name string, digest string, member string) i64 {
		if !s.open() { return 0 }
		result := s.expiry(user, product, id, name, digest, member)
		if !s.open() { return 0 }
		return result
	}
	grant := Grant{s.principal, s.product, room, spec, key, guard}
	until := grant.lease('')
	if until == 0 { return error(unavailable) }
	return grant, until
}

// Only a writer with no outstanding calls may inspect idle pipes.
// Do not report an identical generation as healthy after process loss.
fn (v Version) ready() bool {
	for worker in v.workers {
		mut s := worker.session
		if s.closed || s.busy { return false }
		live, data, dropped := s.child.poll() or { return false }
		if !live || data != '' || dropped != 0 {
			worker.close()
			return false
		}
	}
	return true
}

pub fn (host Host) revision() int {
	s := host.state
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.revision
}

// Reserve the writer until the losing version has fully retired. A second
// proposal must name the revision it reviewed. No request is queued.
fn (mut s HostState) begin(expected int) ! {
	s.gate.lock()
	defer { s.gate.unlock() }
	if !contracts.rollout_begin(s.revision, expected, s.live, s.updating, s.closed) {
		return error(unavailable)
	}
	s.updating = true
}

// Compare a living, healthy generation with the entire approved contract.
// A member, timeout or digest change is a real deployment.
pub fn (host Host) apply(expected int, spec Spec) !int {
	mut s := host.state
	if spec.name != s.name { return error(unavailable) }
	s.begin(expected)!
	defer { s.leave(-1) }
	plugin := Spec{ ...spec, members: spec.members.clone() }
	started := time.now().unix()
	mut leases := []i64{}
	for room in s.rooms {
		_, until := s.authorize(room, plugin)!
		leases << until
	}
	if existing := s.active {
		if existing.base.spec == plugin && existing.ready() {
			return s.publish(existing, started, leases, true)!
		}
	}
	image := build(s.scratch, plugin)!
	mut staged := Version{ base: image }
	mut accepted := false
	defer {
		if !accepted { staged.retire() }
	}
	for i, room in s.rooms {
		grant, until := s.authorize(room, plugin)!
		if until < leases[i] { leases[i] = until }
		child := start_child(grant, image.image, none, started, leases[i])!
		staged.workers << child
	}
	next := s.publish(staged, started, leases, false)!
	accepted = true
	return next
}

// Check earlier rooms again after the last handshake. A late veto or a
// lease expiring while another room starts leaves the old route intact.
fn (mut s HostState) publish(candidate Version, started i64, leases []i64, same bool) !int {
	mut expiry := leases[0]
	for i, worker in candidate.workers {
		until := worker.session.grant.lease('')
		expiry = contracts.rollout_expiry(expiry, leases[i], until)
	}
	live := candidate.ready()
	s.gate.lock()
	allowed := contracts.plugin_publish(started, time.now().unix(), expiry, expiry, s.closed)
	delivery := contracts.rollout_delivered(true, true, !live, !allowed)
	next := contracts.rollout_revision(s.revision, s.rooms.len, candidate.workers.len,
		delivery, s.closed, same)
	previous := s.active
	if next > 0 && !same {
		s.active = candidate
		s.revision = next
	}
	s.gate.unlock()
	if next < 0 { return error(unavailable) }
	if !same {
		if old := previous { old.retire() }
	}
	return next
}

fn (mut s HostState) enter(index int) !Worker {
	s.gate.lock()
	defer { s.gate.unlock() }
	busy := index >= 0 && index < s.busy.len && s.busy[index]
	if !contracts.rollout_call(s.revision, s.rooms.len, index, busy, s.updating, s.closed) {
		return error(unavailable)
	}
	current := s.active or { return error(unavailable) }
	s.live++
	s.busy[index] = true
	return current.workers[index]
}

pub fn (host Host) call(room string, member string, value string) !string {
	mut s := host.state
	index := s.rooms.index(room)
	worker := s.enter(index)!
	answer := worker.call(member, value) or {
		s.leave(index)
		return error(unavailable)
	}
	if !s.leave(index) { return error(unavailable) }
	return answer
}

// The last reader or writer finishes a concurrent close. Until then,
// the address remains reserved, including when an individual child failed.
fn (mut s HostState) leave(index int) bool {
	s.gate.lock()
	if index < 0 {
		s.updating = false
	} else {
		s.busy[index] = false
		s.live--
	}
	open := !s.closed
	s.drain()
	return open
}

pub fn (host Host) close() {
	mut s := host.state
	s.gate.lock()
	s.closed = true
	s.drain()
}

// Called with the gate held. Transfer ownership before releasing the gate.
fn (mut s HostState) drain() {
	cleanup := contracts.rollout_drain(s.closed, s.live, s.updating, s.released)
	if cleanup { s.released = true }
	s.gate.unlock()
	if !cleanup { return }
	if active := s.active { active.retire() }
	for mut address in s.addresses { address.release() }
}
