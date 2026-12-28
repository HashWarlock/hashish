module roomrelay

// Real RFC 6455 loopback transports for a synthetic host registration,
// one local endpoint and its paired channel. No external account or token.
import encoding.base64
import os
import time

struct Socket {
mut:
	peer   &os.Process
	buffer string
	ended  bool
}

fn socket_fixture() !&Socket {
	return &Socket{ peer: os.new_process(os.find_abs_path_of_executable('node')!) }
}

fn (mut s Socket) line() !string {
	t := time.new_stopwatch()
	for !s.buffer.contains('\n') {
		s.buffer += s.peer.stdout_read()
		if s.buffer.len > 16384 || t.elapsed() > 5 * time.second {
			return error('Missing socket event')
		}
		if !s.buffer.contains('\n') { time.sleep(time.millisecond) }
	}
	line := s.buffer.all_before('\n')
	s.buffer = s.buffer[line.len + 1..]
	return line
}

fn (mut s Socket) dial(protocol string) ! {
	s.peer.set_args([os.join_path(@VMODROOT, 'test', 'integration', 'transport-socket.mjs')])
	s.peer.set_environment({
		'HASHISH_LINK_SOCKET_TEST':  '1'
		'HASHISH_RELAY_SOCKET_TEST': protocol
	})
	s.peer.set_redirect_stdio()
	s.peer.run()
	if s.peer.pid <= 0 || s.line()! != 'open' { return error('Socket did not open') }
}

fn (mut s Socket) send(data []u8, binary bool) {
	op := if binary { 'send' } else { 'text' }
	s.peer.stdin_write(op + ' ' + base64.encode(data) + '\n')
}

fn (mut s Socket) read(binary bool) ![]u8 {
	line := s.line()!
	if !line.starts_with(if binary { 'message ' } else { 'text ' }) {
		return error('Frame type changed')
	}
	return base64.decode_strict(line.all_after(' '))!
}

fn (mut s Socket) hangup(code int) {
	if s.peer.status != .running || s.ended { return }
	s.peer.stdin_write('end ${code}\n')
	s.ended = true
}

fn (mut s Socket) reap() {
	if s.peer.status == .not_started { return }
	if s.peer.is_alive() { s.peer.signal_kill() }
	s.peer.wait()
	s.peer.close()
}

struct World {
mut:
	registration &Socket
	local        &Socket
	remote       &Socket
	allow        bool = true
	reports      []int
}

fn test_live_host_and_paired_channel() ! {
	$if !linux {
		return
	}
	if os.getenv('HASHISH_LINK_SOCKET_TEST') != '1' { return }
	mut w := &World{ registration: socket_fixture()!, local: socket_fixture()!, remote: socket_fixture()! }
	defer {
		w.local.reap()
		w.remote.reap()
		w.registration.reap()
	}
	owner := 'sha256:' + 'a'.repeat(64)
	reader := 'sha256:' + 'b'.repeat(64)
	r := new_relay(Adapter{
		owner:        owner
		account:      'owner'
		organization: 'fixture'
		origin:       'https://relay.invalid'
		product:      'billing'
		room:         '3b385249-9a25-411b-bd4d-2bfa341756bc'
		current:      fn [owner] () string { return owner }
		locked:       fn () bool { return false }
		authorize:    fn [mut w, owner, reader] (who string, _ string, _ string, k string) i64 {
			if (k == 'manage' && who == owner) || (k == 'read' && who == reader && w.allow) {
				return time.now().unix_milli() + 60000
			}
			return 0
		}
		connect:      fn [mut w] (protocol string, _ string, _ string, _ bool, _ bool) ! {
			w.registration.dial(protocol)!
		}
		report:       fn [mut w] (users []string, _ []string) ! { w.reports << users.len }
		disconnect:   fn [mut w] () { w.registration.hangup(1001) }
		attach:       fn [mut w, reader] (_ string, who string) !int {
			if who != reader { return 403 }
			w.local.dial('fixture.local')!
			return 101
		}
		pair:         fn [mut w] (_ string, protocol string, ticket string) !int {
			if ticket != 'synthetic' { return 401 }
			w.remote.dial(protocol)!
			return 101
		}
		send:         fn [mut w] (_ string, out bool, data []u8, binary bool) ! {
			if out { w.remote.send(data, binary) } else { w.local.send(data, binary) }
		}
		closed:       fn [mut w] (_ string, code int) {
			w.local.hangup(code)
			w.remote.hangup(code)
		}
	})!
	defer { r.sign_out() }
	link := r.enable([RelayMember{ kind: 'user', subject: 'reviewer', principal: reader }])!
	wire := '{"version":2,"type":"connection_open","connection_id":"5711508b-ea4b-4cee-a639-36ac79701307","kind":"ws","channel_ticket":"synthetic","public_origin":"https://relay.invalid","principal":{"kind":"user","id":"reviewer","organization_id":"fixture"},"request":{"method":"GET","path":"/chord","headers":[["Origin","https://relay.invalid"]]}}'
	w.registration.send(wire.bytes(), false)
	ch := link.open(w.registration.read(false)!.bytestr())!
	for binary in [false, true] {
		payload := if binary { [u8(0), 1, 255, 0, 2] } else { 'Review • Billing'.bytes() }
		w.remote.send(payload, binary)
		assert !ch.forward(false, w.remote.read(binary)!, binary)!
		inbound := w.local.read(binary)!
		assert inbound == payload && !ch.completed(false, payload.len)!
		assert !ch.forward(true, inbound, binary)!
		assert w.remote.read(binary)! == payload
		assert !ch.completed(true, payload.len)!
	}
	w.allow = false
	link.tick()!
	assert w.reports == [1, 0] && ch.code() == 1008
	assert w.local.line()! == 'close 1008'
	assert w.remote.line()! == 'close 1008'
	if _ := ch.forward(true, [u8(1)], true) {
		assert false
	}
	r.sign_out()
	assert w.registration.line()! == 'close 1001'
	println('Loopback host and channel passed. Revocation closed both peers with 1008. Sign-out closed the host with 1001.')
}
