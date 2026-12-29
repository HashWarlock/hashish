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
	gate &sync.Mutex = sync.new_mutex()
mut:
	socket &websocket.Client
	serial int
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
		max_message_bytes: 16384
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
	mut state := &LocalSession{host: site.host, socket: socket, token: token}
	hello := state.exchange(site_hello()!) or { return error(unavailable) }
	if !site_opened(hello) { return error(unavailable) }
	client := LocalClient{state}
	site.host.on_close(fn [client] () ! { client.close() })!
	owned = true
	return client
}

fn (mut s LocalSession) exchange(data []u8) ![]json2.Any {
	s.socket.write(data, .binary_frame)!
	reply := s.socket.read_next_message()!
	if reply.opcode != .binary_frame { return error(unavailable) }
	return chord.decode_binary(reply.payload)!.tuple
}

fn (mut s LocalSession) finish() {
	if s.closed { return }
	s.closed = true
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
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || !s.host.instance.live() || s.serial >= 256 { return error(unavailable) }
	data := site_message([json2.Any('c'), json2.Any(s.serial + 1), json2.Any(1), json2.Any(method), site_part(value)])!
	s.serial++
	reply := s.exchange(data) or {
		s.finish()
		return error(unavailable)
	}
	if !s.host.instance.live() || reply.len != 3 || reply[1].i64() != s.serial {
		s.finish()
		return error(unavailable)
	}
	if reply[0].str() != 'r' { return error(unavailable) }
	return site_value(reply[2])!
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
