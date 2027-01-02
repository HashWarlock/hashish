module testing

import hashish.internal.chord
import hashish.internal.model
import json2
import log
import net
import net.websocket
import sync
import time

@[heap]
struct LocalSession {
	host Host
	token string
	extended bool
	gate &sync.Mutex = sync.new_mutex()
mut:
	socket &websocket.Client
	serial int
	last_hold i64 = 1
	streams map[i64]&ClientStream
	report_wakes map[i64]chan bool
	received i64
	closed bool
}

// A test client never dials a user-provided address, including when a
// test wants to exercise a different Host header.
@[noinit]
pub struct LocalClient {
	state &LocalSession
}

pub fn (site Loopback) client(kind string, id string) !LocalClient {
	return site.client_at(kind, id, site.address)!
}

// A custom authority must include the port sent by the V WebSocket
// client. The dialer always uses the private listener instead of DNS.
pub fn (site Loopback) client_at(kind string, id string, authority string) !LocalClient {
	mut s := site.host.instance
	s.enter()!
	defer { s.work.done() }
	if !authority.contains(':') || !site.accepts(authority) { return error(unavailable) }
	mut quiet := &log.Log{}
	quiet.set_level(.disabled)
	mut socket := websocket.new_client('ws://' + authority + '/chord',
		read_timeout: 3 * time.second
		write_timeout: 3 * time.second
		max_message_bytes: site.options.frame_size()
		logger: quiet
	)!
	token := site.host.token(kind, id)!
	mut owned := false
	defer {
		if !owned {
			socket.dispose()
			s.gate.lock()
			s.issued.delete(token)
			s.gate.unlock()
		}
	}
	socket.header.add(.authorization, 'Bearer ' + token)
	address := site.address
	socket.connect_with_dialer(fn [address] (_ string) !&net.TcpConn {
		return net.dial_tcp(address)!
	}) or { return error(unavailable) }
	socket.header.delete(.authorization)
	mut state := &LocalSession{host: site.host, socket: socket, token: token, extended: site.options.large_segments}
	hello := state.exchange(site_hello()!) or { return error(unavailable) }
	if !site_opened(hello) { return error(unavailable) }
	client := LocalClient{state}
	site.host.on_close(fn [client] () ! { client.close() })!
	owned = true
	return client
}

fn (mut s LocalSession) exchange(data []u8) ![]json2.Any {
	return s.exchange_frame(data)!.tuple
}

fn (mut s LocalSession) exchange_frame(data []u8) !chord.LinkFrame {
	s.socket.write(data, .binary_frame)!
	for _ in 0 .. 1025 {
		reply := s.socket.read_next_message()!
		if reply.opcode != .binary_frame { return error(unavailable) }
		frame := site_frame(reply.payload, s.extended)!
		if !s.pushed(frame.tuple)! { return frame }
	}
	return error(unavailable)
}

fn (mut s LocalSession) finish() {
	if s.closed { return }
	s.closed = true
	// Wake each reporter without waiting for a callback or taking a
	// browser lock while the socket is being retired.
	for _, wake in s.report_wakes {
		select {
			wake <- true {}
			else {}
		}
	}
	s.report_wakes.clear()
	s.streams.clear()
	mut instance := s.host.instance
	instance.gate.lock()
	instance.issued.delete(s.token)
	instance.gate.unlock()
	s.socket.dispose()
}

pub fn (c LocalClient) close() {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.finish()
}

fn (c LocalClient) call(method int, value json2.Any) !json2.Any {
	return c.call_at(1,method,value)!
}

fn (c LocalClient) call_at(id i64,method int, value json2.Any) !json2.Any {
	frame := c.request_at(id, method, chord.PayloadPart{value: value})!
	if frame.tuple.len != 3 { return error(unavailable) }
	return site_value(frame.tuple[2])!
}

fn (c LocalClient) request_at(id i64, method int, body chord.PayloadPart) !chord.LinkFrame {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || !s.host.instance.live() || s.serial >= 256 { return error(unavailable) }
	data := payload_message([json2.Any('c'), json2.Any(s.serial + 1), json2.Any(id),
		json2.Any(method)], body, s.extended) or { return error(unavailable) }
	s.serial++
	reply := s.exchange_frame(data) or {
		s.finish()
		return error(unavailable)
	}
	if !s.host.instance.live() || reply.tuple.len !in [3,4] || reply.tuple[1].i64() != s.serial {
		s.finish()
		return error(unavailable)
	}
	if reply.tuple[0].str() != 'r' { return error(unavailable) }
	return reply
}

pub fn (c LocalClient) principal() !Actor {
	row := c.call(0, json2.null)!.as_map()
	if model.str_field(row, 'kind') == 'person' {
		return Actor{'person', model.str_field(row, 'person'), model.str_field(row, 'signIn')}
	}
	return Actor{'worker', model.str_field(row, 'session'), ''}
}

pub fn (c LocalClient) command(key string, args json2.Any) !json2.Any {
	return c.call(1, json2.Any([json2.Any(key), args]))!
}

pub fn (c LocalClient) addresses() !AddressView {
	row := c.call(2, json2.null)!.as_map()
	return AddressView{model.string_list(row, 'hosts'), model.string_list(row, 'others'), model.str_field(row, 'origin')}
}

pub fn (c LocalClient) change_addresses(delta AddressChange) ![]string {
	answer := c.call(3, model.parse_json(json2.encode(delta))!)!
	return answer.as_array().map(it.str())
}

// A binding belongs only to this client connection. The snapshot and
// grant indices are informational. The server checks every invocation.
@[noinit]
pub struct ClientObject {
	client LocalClient
	id i64
pub:
	permissions []int
	members map[int]json2.Any
}

pub fn (c LocalClient) hold(name string, version int, fingerprint string, params json2.Any) !ClientObject {
	return c.hold_following(name,version,fingerprint,params,[])!
}

pub fn (c LocalClient) hold_following(name string, version int, fingerprint string, params json2.Any, indices []int) !ClientObject {
	return c.hold_at('', name, version, fingerprint, params, indices)!
}

// Hold an object on exactly one named worker. The page has no fallback
// to a server object, a different worker, or a different identity.
pub fn (c LocalClient) hold_session(session string, name string, version int, fingerprint string, params json2.Any, indices []int) !ClientObject {
	if !session_name(session) { return error(unavailable) }
	return c.hold_at(session, name, version, fingerprint, params, indices)!
}

fn (c LocalClient) hold_at(session string, name string, version int, fingerprint string, params json2.Any, indices []int) !ClientObject {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || !s.host.instance.live() || s.last_hold >= 257 || !checked_slots(indices.sorted()) { return error(unavailable) }
	id := s.last_hold + 1
	address := if session == '' {
		json2.Any([json2.Any('server'),json2.Any(map[string]json2.Any{})])
	} else {
		json2.Any([json2.Any('session'),json2.Any({'session': json2.Any(session)})])
	}
	mut request := [json2.Any('H'),json2.Any(id),json2.Any(name),json2.Any(version),
		json2.Any(fingerprint),site_part(params),address]
	mut stream := &ClientStream{}
	if indices.len > 0 {
		stream.follow(indices)
		for _ in 0 .. 5 { request << json2.Any(json2.null) }
		request << json2.Any([json2.Any(indices.map(json2.Any(it))),json2.Any(stream.number)])
	}
	data := site_message(request)!
	s.last_hold = id
	reply := s.exchange(data) or { s.finish();return error(unavailable) }
	if reply.len == 4 && reply[0].str() == 'f' && reply[1].i64() == id {
		code := model.str_field(reply[3].as_map(), 'code')
		if code in ['forbidden', 'worker_refused'] && model.str_field(reply[3].as_map(), 'kind') == 'plugin' {
			return PluginRefusal{reason: code}
		}
	}
	if !s.host.instance.live() || reply.len != 2 || reply[0].str() != 'b' { return error(unavailable) }
	rows := reply[1].as_array()
	if rows.len != 1 { return error(unavailable) }
	row := rows[0].as_array()
	if row[0].i64() != id || (indices.len == 0 && row.len != 3)
		|| (indices.len > 0 && (row.len != 5 || row[4].i64() != stream.number)) { return error(unavailable) }
	if row.len == 5 {
		for item in row[3].as_array() {
			index := item.as_array()[0].i64()
			if index > 255 { return error(unavailable) }
			mut m := stream.members[int(index)] or { return error(unavailable) }
			m.failed = true
			m.waiting = false
		}
	}
	mut members := map[int]json2.Any{}
	for item in row[2].as_array() {
		pair := item.as_array()
		if pair[0].i64() > 255 || pair[0].int() in members { return error(unavailable) }
		idx := pair[0].int()
		value := site_value(pair[1])!
		members[idx] = value
		if mut m := stream.members[idx] {
			if !m.waiting { return error(unavailable) }
			m.value = model.parse_json(model.encode(value))!
			m.waiting = false
		}
	}
	for _, m in stream.members {
		if m.waiting { return error(unavailable) }
	}
	s.streams[id] = stream
	s.acknowledge(false) or { s.finish();return error(unavailable) }
	return ClientObject{c,id,row[1].as_array().map(it.int()),members}
}

pub fn (object ClientObject) call(method int, args json2.Any) !json2.Any {
	return object.client.call_at(object.id,method,args)!
}

// Chord release has no reply. The following ping fences cleanup before
// the caller continues and does not spend a call sequence number.
pub fn (object ClientObject) release() ! {
	mut s := object.client.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || !s.host.instance.live() { return error(unavailable) }
	data := site_message([json2.Any('R'),json2.Any(object.id)])!
	s.socket.write(data,.binary_frame) or { s.finish();return error(unavailable) }
	s.streams.delete(object.id)
	s.fence()!
}
