module testing

import crypto.sha1
import encoding.base64
import hashish.internal.contracts
import hashish.internal.roomplugins
import net
import net.websocket
import time

pub type AddressGrant = roomplugins.AddressGrant
pub type AddressChange = roomplugins.AddressChange
pub type AddressView = roomplugins.AddressView

pub struct ListenerOptions {
pub:
	// Without this callback there is no public-address fixture. It runs
	// before a read or write and again before returning or committing.
	authorize ?fn (Actor, bool) AddressGrant
	other     []string
	objects   []TestObject
	sessions  []SessionRoute
	preferences bool
	// Allow a 1 MiB segment budget in addition to 16 KiB of metadata.
	large_segments bool
}

@[noinit]
pub struct Loopback {
	host    Host
	options ListenerOptions
	sessions map[string][]TestObject
	router  ?roomplugins.Addresses
	isolate_commands bool
pub:
	address string
}

// No default port or network interface. Start at most once per server.
// Stop retires identities, drains actions, closes owned clients and joins
// the acceptor and its bounded worker pool before removing storage.
pub fn (h Host) loopback(options ListenerOptions) !Loopback {
	return h.probe_loopback(options, false)!
}

fn (h Host) probe_loopback(options ListenerOptions, isolate_commands bool) !Loopback {
	mut s := h.instance
	s.enter()!
	defer { s.work.done() }
	sessions := h.session_routes(options.sessions)!
	mut registered := options.objects.clone()
	if registered.any(it.name in [preference_name, locale_name]) { return error(unavailable) }
	mut hub := &PreferenceHub{ server: h }
	if options.preferences { registered << preference_object(mut hub) }
	mut objects := test_objects(registered)!
	objects << locale_object(mut hub, options.preferences && s.plan.plugins.any(it.name == 'pi.chrome'))
	mut router := ?roomplugins.Addresses(none)
	if options.authorize != none {
		router = roomplugins.public_addresses(s.tree.dirs.data, options.other, fn (_ bool) AddressGrant {
			return AddressGrant{}
		})!
	} else if options.other.len > 0 { return error(unavailable) }
	mut socket := net.listen_tcp(.ip, '127.0.0.1:0')!
	mut attached := false
	defer {
		if !attached { socket.close() or {} }
	}
	address := socket.addr()!.str()
	socket.set_accept_timeout(50 * time.millisecond)
	s.gate.lock()
	defer { s.gate.unlock() }
	if !contracts.fixture_listen(s.plan.tier == 3, s.active, s.listener == none,
		address.starts_with('127.0.0.1:')) { return error(unavailable) }
	site := Loopback{h, ListenerOptions{...options, other: options.other.clone(), objects: objects, sessions: []}, sessions, router, isolate_commands, address}
	s.listener = spawn site.accept(mut socket)
	attached = true
	return site
}

fn (site Loopback) accepts(name string) bool {
	if name == site.address { return true }
	router := site.router or { return false }
	return site.host.instance.tree.intact() && router.admits(name)
}

fn (site Loopback) accept(mut listener net.TcpListener) {
	defer { listener.close() or {} }
	connections := chan &net.TcpConn{cap: 4}
	mut pool := []thread{}
	for _ in 0 .. 6 { pool << spawn site.worker(connections) }
	defer {
		connections.close()
		pool.wait()
	}
	for site.host.instance.live() {
		mut conn := listener.accept() or {
			if err.code() == net.err_timed_out.code() { continue }
			return
		}
		select {
			connections <- conn {}
			else { conn.close() or {} }
		}
	}
}

fn (site Loopback) worker(connections chan &net.TcpConn) {
	for {
		mut conn := <-connections or { break }
		if site.host.instance.live() { site.exchange(mut conn) or {} }
		conn.close() or {}
	}
}

struct Probe {
	host   string
	bearer string
	http   bool
	key    string
}

// Parse just the two GET routes. No body, pipelining, redirects, cookies,
// proxies, browser origins or ambiguous headers. Keep authentication
// errors and bearer values out of test output.
fn probe_request(raw string) !Probe {
	if !raw.ends_with('\r\n\r\n') || raw.len > 8192 { return error(unavailable) }
	lines := raw[..raw.len - 4].split('\r\n')
	if lines.len < 2 || lines.len > 33 { return error(unavailable) }
	mut headers := map[string]string{}
	for line in lines[1..] {
		if !line.contains(':') || line.bytes().any((it < 32 && it != 9) || it > 126) {
			return error(unavailable)
		}
		key := line.all_before(':').to_lower_ascii()
		if key == '' || !key.bytes().all(it.is_alnum() || it == `-`) || key in headers
			|| key in ['origin', 'cookie', 'transfer-encoding', 'content-length', 'proxy-authorization'] {
			return error(unavailable)
		}
		headers[key] = line.all_after(':').trim_left(' \t')
	}
	authority := headers['host'] or { return error(unavailable) }
	bearer := headers['authorization'] or { '' }
	if lines[0] == 'GET /_probe/principal HTTP/1.1' && 'upgrade' !in headers {
		return Probe{authority, bearer, true, ''}
	}
	if lines[0] != 'GET /chord HTTP/1.1' || headers['upgrade'].to_lower_ascii() != 'websocket'
		|| headers['connection'].to_lower_ascii() != 'upgrade' || headers['sec-websocket-version'] != '13' {
		return error(unavailable)
	}
	key := headers['sec-websocket-key']
	if key.len != 24 { return error(unavailable) }
	bytes := base64.decode_strict(key)!
	if bytes.len != 16 || base64.encode(bytes) != key { return error(unavailable) }
	return Probe{authority, bearer, false, key}
}

fn probe_response(mut conn net.TcpConn, code int, body string) ! {
	status := match code {
		200 { '200 OK' }
		401 { '401 Unauthorized' }
		403 { '403 Forbidden' }
		else { '400 Bad Request' }
	}
	conn.write_string('HTTP/1.1 ${status}\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: ${body.len}\r\n\r\n' + body)!
}

fn (site Loopback) exchange(mut conn net.TcpConn) ! {
	net.set_blocking(conn.handle, false)!
	conn.set_read_deadline(time.now().add(2 * time.second))
	conn.set_write_timeout(2 * time.second)
	mut input := []u8{}
	mut buf := []u8{len: 4096}
	for input.len < 8192 {
		n := conn.read(mut buf)!
		if n <= 0 { return }
		input << buf[..n]
		if input.bytestr().contains('\r\n\r\n') { break }
	}
	req := probe_request(input.bytestr()) or {
		probe_response(mut conn, 400, '')!
		return
	}
	actor := site.host.authenticate(req.bearer)
	status := contracts.fixture_http(site.host.instance.live(), site.accepts(req.host), actor != none,
		req.http, req.key != '')
	if status != 101 {
		mut response := ''
		if status == 200 {
			person := actor or { return error(unavailable) }
			response = probe_body(person)
		}
		probe_response(mut conn, status, response)!
		return
	}
	// RFC 6455 section 4.2.2. Authentication uses only the server's
	// synthetic sign-in, independently of this handshake.
	digest := base64.encode(sha1.sum((req.key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').bytes()))
	conn.write_string('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${digest}\r\n\r\n')!
	site.frames(mut conn, req)!
}

// V's decoder handles masking, control frames and continuation frames.
// Lengths above 65535 require the full network-order 64-bit field.
fn site_write(mut conn net.TcpConn, opcode u8, data []u8) ! {
	header := contracts.fixture_header(opcode == 2, data.len)
	if header == 0 { return error(unavailable) }
	mut wire := []u8{cap: header + data.len}
	wire << u8(0x80) | opcode
	match header {
		2 { wire << u8(data.len) }
		4 {
			wire << u8(126)
			wire << u8(data.len >> 8)
			wire << u8(data.len)
		}
		else {
			wire << u8(127)
			for shift := 56; shift >= 0; shift -= 8 { wire << u8(u64(data.len) >> shift) }
		}
	}
	wire << data
	if conn.write(wire)! != wire.len { return error(unavailable) }
}

// An idle tick may flush pushes, but must never consume a client frame.
// TcpConn.read with an absolute deadline can return a timeout *after*
// recv succeeds. Poll for readiness first and clear that deadline before
// the sole reader receives bytes. Read errors always close the session.
fn frame_ready(mut conn net.TcpConn, idle bool) !bool {
	if !idle {
		conn.set_read_deadline(time.now().add(2 * time.second))
		return true
	}
	conn.set_read_deadline(time.now().add(200 * time.millisecond))
	conn.wait_for_read() or {
		if err.code() == net.err_timed_out.code() { return false }
		return err
	}
	conn.set_read_deadline(time.Time{})
	return true
}

fn (site Loopback) frames(mut conn net.TcpConn, req Probe) ! {
	limit := site.options.frame_size()
	mut decoder := websocket.ServerFrameDecoder{max_message_bytes: limit}
	mut input := []u8{}
	mut buf := []u8{len: if site.options.large_segments { 65536 } else { 4096 }}
	mut remote := ObjectSession{site:site,req:req}
	defer { remote.dispose() }
	mut sequence := 0
	mut fragmented := false
	conn.set_read_timeout(2 * time.second)
	for site.host.instance.live() {
		f := decoder.decode(mut input)
		match f.kind {
			.failure { return }
			.need_more {
				if !frame_ready(mut conn, contracts.fixture_poll(sequence, input.len, fragmented))! {
					remote.flush(mut conn)!
					continue
				}
				n := conn.read(mut buf)!
				if n <= 0 || input.len + n > limit + buf.len + 14 { return }
				input << buf[..n]
				continue
			}
			.control {
				if f.opcode == .close {
					site_write(mut conn, 8, f.payload)!
					return
				}
				if f.opcode == .ping { site_write(mut conn, 10, f.payload)! }
			}
			.fragment { fragmented = true }
			.message {
				fragmented = false
				if f.opcode != .binary_frame { return }
				data, advance := remote.receive(sequence,f.payload)!
				if advance { sequence++ }
				if remote.fence || data.len == 0 || advance {
					remote.fence = false
					remote.flush(mut conn)!
				}
				if data.len == 0 {
					input = input[f.consumed..].clone()
					continue
				}
				if !remote.release_reply() { return }
				open := site.host.instance.live()
				allowed := site.accepts(req.host)
				signed := site.host.authenticate(req.bearer) != none
				if data.len <= 16384 {
					if !contracts.fixture_release(open, allowed, signed, data.len) { return }
				} else if !contracts.fixture_payload_release(open, allowed, signed,
					site.options.large_segments, data.len) { return }
				site_write(mut conn, 2, data)!
			}
		}
		input = input[f.consumed..].clone()
	}
}
