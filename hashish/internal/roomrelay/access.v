module roomrelay

// Local policy and access mirror for one signed-in product host. Based
// on Roam radius/reported-access.ts, access-report.ts and remote-link.ts
// (MIT, docs/vroom/PI-LICENSE). The owner loop serializes all callbacks.
import hashish.internal.contracts
import hashish.internal.model { valid_principal }
import hashish.internal.roombridge
import hashish.internal.roomfs
import time

const unavailable = 'Vroom relay unavailable'

pub struct RelayMember {
pub:
	kind      string
	subject   string
	principal string
}

// The host supplies the trusted tenant, origin, identity mapping, socket
// adapters and credential provider. Only the one-use channel ticket (if
// selected) crosses the pairing callback. An empty ticket requests a
// fresh bearer from the adapter's keystore. No inbound URL is dialed.
pub struct Adapter {
pub:
	owner        string
	account      string
	organization string
	product      string
	room         string
	origin       string
	current      fn () string @[required]
	locked       fn () bool   @[required]
	authorize    fn (string, string, string, string) i64 @[required]
	// protocol, bridge channel, invitation prefix, tickets, replace
	connect    fn (string, string, string, bool, bool) ! @[required]
	report     fn ([]string, []string) !                 @[required]
	disconnect fn () @[required]
	// Upgrade a fixed local endpoint, then the fixed relay endpoint.
	// Return 101 for success or a rejection status. Errors never retry.
	attach fn (string, string) !int         @[required]
	pair   fn (string, string, string) !int @[required]
	send   fn (string, bool, []u8, bool) !  @[required]
	closed fn (string, int)                 @[required]
}

@[noinit]
pub struct Relay {
	state &State
}

@[noinit]
pub struct Link {
	state      &State
	generation i64
}

struct State {
	host Adapter
	wall fn () i64 @[required]
mut:
	busy       bool
	signed_out bool
	enabled    bool
	connected  bool
	generation i64
	checked    i64
	expires    i64 = max_i64
	heard      i64
	pinged     i64
	people     map[string]RelayMember
	users      []string
	guests     []string
	channels   map[string]&Pipe
}

fn identifier(s string) bool {
	return s.len >= 1 && s.len <= 128 && s.bytes().all(it.is_alnum() || it in [`_`, `-`, `.`, `:`,
		`@`])
}

pub fn new_relay(host Adapter) !Relay {
	return with_clock(host, fn () i64 { return time.now().unix_milli() })!
}

fn with_clock(h Adapter, wall fn () i64) !Relay {
	if !valid_principal(h.owner) || !identifier(h.account) || !identifier(h.organization)
		|| !roomfs.valid_product(h.product) || !roomfs.valid_room(h.room) || !roombridge.valid_origin(h.origin) {
		return error(unavailable)
	}
	return Relay{&State{ host: h, wall: wall }}
}

fn (mut s State) enter() ! {
	if s.busy || s.signed_out { return error(unavailable) }
	s.busy = true
}

fn (mut s State) leave() {
	if s.signed_out || (!s.enabled && s.connected) { s.shutdown(false) }
	s.busy = false
}

fn (mut s State) shutdown(clear bool) {
	active := s.connected
	s.connected = false
	s.enabled = false
	for id in s.channels.keys() {
		mut c := s.channels[id] or { continue }
		s.retire(mut c, 1001)
	}
	s.people.clear()
	s.users = []
	s.guests = []
	if active {
		if clear { s.host.report([], []) or {} }
		s.host.disconnect()
	}
}

pub fn (r Relay) sign_out() {
	mut s := r.state
	s.signed_out = true
	if !s.busy {
		s.busy = true
		s.leave()
	}
}

fn (s &State) grant(principal string, action string) i64 {
	return s.host.authorize(principal, s.host.product, s.host.room, action)
}

fn (mut s State) live(generation i64) bool {
	if s.signed_out || !s.connected || generation != s.generation { return false }
	present := s.host.current() == s.host.owner
	fresh := s.grant(s.host.owner, 'manage')
	locked := s.host.locked()
	now := s.wall()
	s.expires = contracts.consent_deadline(s.checked, now, s.expires, fresh)
	s.checked = now
	if !contracts.relay_live(s.enabled, s.connected, present && !s.signed_out, !locked && s.expires > 0, s.generation, generation) {
		s.shutdown(false)
		return false
	}
	return true
}

pub fn (r Relay) status() string {
	mut s := r.state
	s.enter() or { return 'off' }
	defer { s.leave() }
	if !s.live(s.generation) { return 'off' }
	return 'online'
}

fn (mut s State) owner(enable bool) bool {
	current := s.host.current()
	expiry := s.grant(s.host.owner, 'manage')
	locked := s.host.locked()
	now := s.wall()
	if !contracts.relay_manage(current == s.host.owner, current != '' && !s.signed_out, expiry > now && now > 0, enable, locked) {
		if s.connected { s.shutdown(false) }
		return false
	}
	if !s.connected {
		s.expires = expiry
		s.checked = now
	}
	return true
}

// Switching on always starts with a fresh grant and an acknowledged
// report. Repeating the request refreshes access without a second dial.
pub fn (r Relay) enable(identities []RelayMember) !Link {
	mut s := r.state
	s.enter()!
	defer { s.leave() }
	if !s.owner(true) { return error(unavailable) }
	fresh := !s.connected
	if fresh {
		generation := contracts.bridge_next(s.generation, s.signed_out)
		if generation == 0 { return error(unavailable) }
		s.generation = generation
		s.enabled = true
		s.host.connect('pi-server.host.v6', 'pi-host', '/_pi-roam/invite/', true, true) or {
			s.enabled = false
			s.host.disconnect()
			return error(unavailable)
		}
		s.connected = true
		s.heard = s.wall()
		s.pinged = s.heard
	}
	s.mirror(identities, fresh) or {
		s.shutdown(true)
		return error(unavailable)
	}
	return Link{s, s.generation}
}

pub fn (r Relay) disable() ! {
	mut s := r.state
	s.enter()!
	defer { s.leave() }
	if !s.owner(false) { return error(unavailable) }
	s.shutdown(true)
}

// Role loss retires existing channels before any new report is sent.
// A failed or oversized report disconnects the link rather than exposing
// entries for which the relay has not acknowledged the current policy.
fn (mut s State) mirror(identities []RelayMember, force bool) ! {
	if !s.live(s.generation) || identities.len > 100000 { return error(unavailable) }
	mut next := map[string]RelayMember{}
	mut assignments := map[string]string{}
	mut users := []string{}
	mut guests := []string{}
	for row in identities {
		if !identifier(row.subject) || !valid_principal(row.principal) || row.kind !in [
			'user',
			'guest',
		] {
			return error(unavailable)
		}
		key := row.kind + '/' + row.subject
		// Detect ambiguous identities even when one assignment has no
		// active grant. Filtering first could authorize the wrong account.
		if previous := assignments[key] {
			if previous != row.principal { return error(unavailable) }
			continue
		}
		assignments[key] = row.principal
		owner := row.principal == s.host.owner || (row.kind == 'user' && row.subject == s.host.account)
		expires := s.grant(row.principal, 'read')
		now := s.wall()
		role := contracts.relay_member(owner, row.kind == 'user', row.kind == 'guest', expires > now, now >= s.checked && !s.signed_out)
		if role == 0 { continue }
		next[key] = row
		if role == 1 { users << row.subject } else { guests << row.subject }
		if !contracts.relay_limit(users.len, guests.len) { return error(unavailable) }
	}
	users.sort()
	guests.sort()
	s.people = next.move()
	for id in s.channels.keys() {
		mut c := s.channels[id] or { continue }
		if !s.active(mut c) { s.retire(mut c, 1008) }
	}
	if !s.live(s.generation) { return error(unavailable) }
	if force || s.users != users || s.guests != guests {
		s.host.report(users.clone(), guests.clone()) or { return error(unavailable) }
		if !s.live(s.generation) { return error(unavailable) }
		s.users = users
		s.guests = guests
	}
}

pub fn (link Link) refresh(identities []RelayMember) ! {
	mut s := link.state
	s.enter()!
	defer { s.leave() }
	if !s.live(link.generation) { return error(unavailable) }
	s.mirror(identities, false) or {
		s.shutdown(true)
		return error(unavailable)
	}
}

pub fn (link Link) close() {
	mut s := link.state
	if s.generation != link.generation { return }
	if s.busy {
		s.enabled = false
		return
	}
	s.busy = true
	s.shutdown(false)
	s.leave()
}
