module chord

// Opt-in, real binary WebSocket on an ephemeral IPv4 loopback port. Node's
// built-in client and a one-use echo peer exchange synthetic Chord frames.
// The production adapter sees only its normal WebSocketLike callbacks.
import encoding.base64
import os
import time

struct LoopbackSocket {
mut:
	child  &os.Process
	mode   string
	events map[WebSocketEvent]fn (WebSocketData)
	unread string
	code   int
}

fn (_ &LoopbackSocket) ready_state() int {
	return 0
}

fn (mut s LoopbackSocket) set_binary_type(value string) {
	s.mode = value
}

fn (mut s LoopbackSocket) add_listener(event WebSocketEvent, listener fn (WebSocketData)) int {
	s.events[event] = listener
	return int(event)
}

fn (mut s LoopbackSocket) remove_listener(event WebSocketEvent, token int) {
	if token == int(event) {
		s.events.delete(event)
	}
}

fn (mut s LoopbackSocket) send(data []u8) ! {
	if s.mode != 'arraybuffer' { return error('Expected binary frames') }
	s.child.stdin_write('send ' + base64.encode(data) + '\n')
}

fn (mut s LoopbackSocket) close() {
	s.child.stdin_write('close\n')
}

fn (mut s LoopbackSocket) pump() ! {
	timer := time.new_stopwatch()
	for !s.unread.contains('\n') {
		s.unread += s.child.stdout_read()
		if s.unread.len > 16384 || timer.elapsed() > 5 * time.second {
			return error('Invalid or missing WebSocket event')
		}
		if !s.unread.contains('\n') { time.sleep(2 * time.millisecond) }
	}
	line := s.unread.all_before('\n')
	s.unread = s.unread[line.len + 1..]
	if line == 'open' {
		s.events[.open]!('')
	} else if line.starts_with('message ') {
		data := base64.decode_strict(line[8..])!
		s.events[.message]!(data)
	} else if line.starts_with('close ') {
		s.code = line[6..].int()
		s.events[.close]!('')
	} else {
		return error('Unexpected WebSocket event')
	}
}

struct LoopbackInbox {
mut:
	frames [][]u8
	closes int
}

fn test_web_socket_real_node_loopback() ! {
	$if !linux {
		return
	}
	if os.getenv('HASHISH_LINK_SOCKET_TEST') != '1' { return }
	mut child := os.new_process(os.find_abs_path_of_executable('node')!)
	child.set_args([os.join_path(@VMODROOT, 'test', 'integration', 'transport-socket.mjs')])
	child.set_environment({
		'HASHISH_LINK_SOCKET_TEST': '1'
	})
	child.set_redirect_stdio()
	child.run()
	defer {
		if child.is_alive() { child.signal_kill() }
		child.wait()
		child.close()
	}
	assert child.pid > 0
	mut socket := &LoopbackSocket{ child: child }
	mut link := web_socket_link(mut socket)
	mut inbox := &LoopbackInbox{}
	link.on_message(fn [mut inbox] (data []u8) {
		inbox.frames << data.clone()
	})
	link.on_close(fn [mut inbox] () {
		inbox.closes++
	})
	mut endpoint := link_channel(LinkChannelOptions{
		codec:       .binary
		incarnation: '00000000-0000-7000-8000-000000000000'
	}, 0)!
	hello := endpoint.start()![0].data
	link.send(hello)
	assert link.pending.len == 1
	socket.pump()! // open flushes the queued hello
	socket.pump()! // echoed hello
	assert inbox.frames == [hello]
	assert endpoint.receive(inbox.frames[0], 1)![0].kind == .opened
	// Exercise the extended length header and arbitrary binary bytes.
	tuple := '["r",7,[0,"delivery"],[512]]\n'
	mut text := tuple.bytes()
	text << []u8{len: 512, init: u8(index)}
	frame := decode_text(text)!
	link.send(endpoint.send(frame)![0].data)
	socket.pump()!
	assert inbox.frames.len == 2
	effect := endpoint.receive(inbox.frames[1], 2)![0]
	assert effect.kind == .message && encode_text(effect.frame)! == text
	assert endpoint.resume(effect.token, true)!.len == 0
	// The fixture's 4 KiB maxPayload is smaller than the adapter limit.
	link.send([]u8{len: 4097})
	socket.pump()!
	assert socket.code == 1009 && socket.events.len == 0
	assert inbox.frames.len == 2 && inbox.closes == 1 && link.is_closed()
	assert endpoint.peer_closed()![0].reason == .peer
	child.wait()
	assert child.code == 0
}
