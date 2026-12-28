module roomrelay

// Radius v2 connection controls, fixed to the registered Chord endpoint.
// The relay must be authenticated by the adapter before delivering controls.
// MIT, docs/vroom/PI-LICENSE, radius/remote-protocol.ts and remote-link.ts.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.roomfs
import hashish.internal.schema
import json2

fn control(raw string) !map[string]json2.Any {
	if raw.len >= 16384 { return error(unavailable) }
	v := chord.read_link_json(raw.bytes()) or { return error(unavailable) }
	if v !is map[string]json2.Any { return error(unavailable) }
	n, code := schema.schema_integer(field(v, 'version'))
	if code != 0 || n != 2 { return error(unavailable) }
	return v
}

fn channel_id(m map[string]json2.Any) !string {
	id := str_field(m, 'connection_id')
	if !roomfs.valid_room(id) || id[14] != `4` || id[19] !in [`8`, `9`, `a`, `b`] {
		return error(unavailable)
	}
	return id
}

fn right_headers(headers []json2.Any, origin string) bool {
	if headers.len > 256 { return false }
	mut found := false
	for row in headers {
		if row !is []json2.Any { return false }
		pair := row.as_array()
		if pair.len != 2 || pair[0] !is string || pair[1] !is string { return false }
		name := pair[0].str().to_lower()
		value := pair[1].str()
		if name == '' || !name.bytes().all(it.is_alnum() || it == `-`) || value.bytes().any(it < 32 || it == 127) {
			return false
		}
		if name == 'origin' {
			if found || value != origin { return false }
			found = true
		}
	}
	return found
}

fn approved_request(m map[string]json2.Any, origin string) bool {
	if str_field(m, 'type') != 'connection_open' || str_field(m, 'kind') != 'ws'
		|| str_field(m, 'public_origin') != origin || 'forward' in m || 'server_name' in m {
		return false
	}
	head := field(m, 'request')
	if head !is map[string]json2.Any { return false }
	if head.len != 3 || str_field(head, 'method') != 'GET' || str_field(head, 'path') != '/chord' {
		return false
	}
	headers := field(head, 'headers')
	if headers !is []json2.Any { return false }
	return right_headers(headers, origin)
}

// Identities come from the trusted access snapshot, never from a
// principal supplied as a local user ID by a peer.
fn (s &State) identity(m map[string]json2.Any) !RelayMember {
	v := field(m, 'principal')
	if v !is map[string]json2.Any { return error(unavailable) }
	kind := str_field(v, 'kind')
	id := str_field(v, 'id')
	if !identifier(id) { return error(unavailable) }
	org := str_field(v, 'organization_id')
	// Guests may omit the organization. Reject any explicit mismatch.
	if 'organization_id' in v && org != s.host.organization { return error(unavailable) }
	key := kind + '/' + id
	row := s.people[key] or { RelayMember{} }
	decision := contracts.relay_principal(kind == 'user', kind == 'service_account', kind == 'guest',
		org == s.host.organization, id == s.host.account, 'joining' in v, row.principal != '')
	if decision == 1 { return RelayMember{ kind: 'owner', subject: id, principal: s.host.owner } }
	if decision == 2 || decision == 3 { return row }
	return error(unavailable)
}

// No secrets or raw errors are included in results. Passing an empty
// credential to pair means the trusted socket adapter obtains a new
// bearer from the system keystore for that attempt only.
fn (mut s State) pair(mut c Pipe, msg map[string]json2.Any) ! {
	ticket := str_field(msg, 'channel_ticket')
	present := 'channel_ticket' in msg
	valid := ticket.bytes().all(it >= 33 && it <= 126)
	method := contracts.relay_pair(present, ticket.len, valid, false, false)
	if method == 0 { return error(unavailable) }
	local := s.host.attach(c.id, c.row.principal) or { return error(unavailable) }
	if local != 101 {
		if local in [401, 403] { c.refusal = 1008 }
		return error(unavailable)
	}
	mut mode := method
	for i in 0 .. 2 {
		if !s.active(mut c) { return error(unavailable) }
		status := s.host.pair(c.id, 'pi-server.channel.v1', if mode == 1 { ticket } else { '' }) or { return error(unavailable) }
		if status == 101 {
			if !s.active(mut c) { return error(unavailable) }
			c.paired = true
			return
		}
		if status < 400 || status > 599 { return error(unavailable) }
		mode = contracts.relay_pair(present, ticket.len, valid, true, i > 0)
		if mode != 2 { break }
	}
	return error(unavailable)
}

// Control frames come only from this generation's host socket. A
// rejected connection closes both adapters even after a partial upgrade.
pub fn (link Link) open(raw string) !Channel {
	mut s := link.state
	s.enter()!
	defer { s.leave() }
	if !s.live(link.generation) { return error(unavailable) }
	msg := control(raw)!
	id := channel_id(msg)!
	row := s.identity(msg)!
	expiry := s.grant(row.principal, 'read')
	live := s.live(link.generation)
	if !contracts.relay_channel(live, approved_request(msg, s.host.origin), expiry > s.checked, id in s.channels, s.channels.len) {
		return error(unavailable)
	}
	s.heard = s.checked
	mut c := &Pipe{ id: id, row: row, generation: link.generation, expires: expiry }
	s.channels[id] = c
	s.pair(mut c, msg) or {
		s.retire(mut c, c.refusal)
		return error(unavailable)
	}
	return Channel{s, c}
}

pub fn (link Link) control(raw string) !string {
	mut s := link.state
	s.enter()!
	defer { s.leave() }
	if !s.live(link.generation) { return error(unavailable) }
	m := control(raw)!
	kind := str_field(m, 'type')
	if kind == 'connection_close' {
		id := channel_id(m)!
		if 'code' in m {
			_, invalid := schema.schema_integer(field(m, 'code'))
			if invalid != 0 { return error(unavailable) }
		}
		if mut pipe := s.channels[id] { s.retire(mut pipe, 1001) }
	} else if kind !in ['ping', 'pong'] {
		return error(unavailable)
	}
	s.heard = s.checked
	return if kind == 'ping' { '{"version":2,"type":"pong"}' } else { '' }
}

pub fn (link Link) tick() !string {
	mut s := link.state
	s.enter()!
	defer { s.leave() }
	if !s.live(link.generation) { return error(unavailable) }
	// A timed-out grant must also disappear from the remote roster
	// when the host receives no further input. New grants need refresh.
	mut current := []RelayMember{cap: s.people.len}
	for _, identity in s.people { current << identity }
	s.mirror(current, false) or {
		s.shutdown(true)
		return error(unavailable)
	}
	if !s.live(link.generation) { return error(unavailable) }
	match contracts.relay_heartbeat(s.checked, s.heard, s.pinged) {
		1 {
			s.pinged = s.checked
			return '{"version":2,"type":"ping"}'
		}
		2 {
			s.shutdown(false)
			return error(unavailable)
		}
		else { return '' }
	}
}
