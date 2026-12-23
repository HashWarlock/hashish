module chord

struct SocketTestSlot {
	event  WebSocketEvent
	notify fn (WebSocketData) @[required]
}

// Test ports are synchronous so open, send and teardown may explicitly
// re-enter the link without sleeps, timers, DNS or a listening socket.
struct SocketTestPort {
mut:
	state           int
	binary_type     string = 'blob'
	serial          int
	slots           map[int]SocketTestSlot
	sent            [][]u8
	closes          int
	fail_send       bool
	close_on_attach bool
	reenter_detach  bool
	inline_close    bool
	transmit        ?fn ([]u8)
}

fn (p &SocketTestPort) ready_state() int {
	return p.state
}

fn (mut p SocketTestPort) set_binary_type(value string) {
	p.binary_type = value
}

fn (mut p SocketTestPort) add_listener(event WebSocketEvent, listener fn (WebSocketData)) int {
	token := p.serial
	p.serial++
	p.slots[token] = SocketTestSlot{event, listener}
	if p.close_on_attach && event == .close {
		listener('')
	}
	return token
}

fn (mut p SocketTestPort) remove_listener(event WebSocketEvent, token int) {
	if token == -1 { return }
	slot := p.slots[token] or { panic('Listener already removed') }
	assert slot.event == event
	p.slots.delete(token)
	if p.reenter_detach { slot.notify([u8(77)]) }
}

fn (mut p SocketTestPort) send(data []u8) ! {
	if p.fail_send { return error('Write refused') }
	p.sent << data.clone()
	if relay := p.transmit { relay(data) }
}

fn (mut p SocketTestPort) close() {
	p.closes++
	p.state = 3
	if p.inline_close {
		p.emit(.error, '')
		p.emit(.close, '')
	}
}

fn (mut p SocketTestPort) emit(event WebSocketEvent, data WebSocketData) {
	if event == .open { p.state = 1 }
	if event == .close { p.state = 3 }
	for slot in p.slots.values() {
		if slot.event == event { slot.notify(data) }
	}
}

struct SocketTestLog {
mut:
	received [][]u8
	closed   int
}

fn socket_test_listen(mut link ByteLink) &SocketTestLog {
	mut log := &SocketTestLog{}
	link.on_message(fn [mut log] (frame []u8) {
		log.received << frame.clone()
	})
	link.on_close(fn [mut log] () {
		log.closed++
	})
	return log
}

fn test_socket_connecting_buffers_ordered_binary_frames_and_owns_early_bytes() {
	mut port := &SocketTestPort{}
	mut link := web_socket_link(mut port)
	assert port.binary_type == 'arraybuffer' && port.slots.len == 4
	mut original := []u8{cap: 65536}
	original << u8(1)
	link.send(original)
	assert link.pending[0].cap == 1
	original[0] = 2
	link.send(original)
	assert port.sent.len == 0
	port.emit(.open, '')
	port.emit(.open, '')
	link.send([]u8{})
	assert port.sent == [[u8(1)], [u8(2)], []u8{}]
	port.emit(.message, original)
	original[0] = 3
	log := socket_test_listen(mut link)
	port.emit(.message, [u8(7)])
	port.emit(.message, []u8{})
	assert log.received == [[u8(2)], [u8(7)], []u8{}]
	port.emit(.close, '')
	assert log.closed == 1 && port.slots.len == 0 && link.socket == none
}

fn test_socket_closing_and_closed_return_immediate_terminated_end() {
	for state in [2, 3] {
		mut port := &SocketTestPort{ state: state }
		mut link := web_socket_link(mut port)
		assert link.is_closed() && port.binary_type == 'blob'
		log := socket_test_listen(mut link)
		link.send([u8(2)])
		link.close()
		assert log.closed == 1 && port.closes == 0 && port.slots.len == 0 && port.sent.len == 0
	}
}

fn test_socket_remote_close_error_text_and_throwing_send_notify_once() {
	for reason in ['close', 'error', 'text', 'send'] {
		mut port := &SocketTestPort{ state: 1 }
		mut link := web_socket_link(mut port)
		assert port.slots.len == 3
		log := socket_test_listen(mut link)
		match reason {
			'close' { port.emit(.close, '') }
			'error' { port.emit(.error, '') }
			'text' { port.emit(.message, 'text') }
			else {
				port.fail_send = true
				link.send([u8(1)])
			}
		}
		assert link.is_closed() && log.closed == 1
		assert port.closes == int(reason in ['text', 'send'])
		port.emit(.message, [u8(4)])
		port.emit(.error, '')
		port.emit(.close, '')
		link.close()
		link.send([u8(5)])
		assert port.slots.len == 0 && port.sent.len == 0
		assert log.closed == 1 && log.received.len == 0
	}
}

fn test_socket_late_error_after_local_close_keeps_only_terminal_handlers() {
	mut port := &SocketTestPort{}
	mut link := web_socket_link(mut port)
	log := socket_test_listen(mut link)
	link.send([u8(4)])
	link.close()
	assert port.closes == 1 && log.closed == 1 && port.slots.len == 2
	assert port.slots.values().all(it.event in [WebSocketEvent.error, .close])
	assert link.pending.len == 0 && link.pending_bytes == 0
	port.emit(.open, '')
	port.emit(.error, '')
	assert port.sent.len == 0 && port.slots.len == 2
	port.emit(.close, '')
	assert port.slots.len == 0 && log.closed == 1 && link.socket == none
}

fn test_socket_reentrant_open_flush_send_message_close_and_registration() {
	mut port := &SocketTestPort{ inline_close: true, reenter_detach: true }
	mut link := web_socket_link(mut port)
	mut log := &SocketTestLog{}
	link.on_close(fn [mut log, mut link] () {
		log.closed++
		link.send([u8(8)])
		link.close()
	})
	link.on_message(fn [mut log, mut link] (frame []u8) {
		log.received << frame.clone()
		if frame[0] == 1 {
			link.send([u8(9)])
		} else {
			link.close()
		}
	})
	port.transmit = fn [mut port] (data []u8) {
		port.emit(.message, data)
	}
	link.send([u8(1)])
	link.send([u8(2)])
	port.emit(.open, '')
	assert port.sent == [[u8(1)], [u8(9)]]
	assert log.received == port.sent && log.closed == 1
	assert port.closes == 1 && port.slots.len == 0
	mut ended := &SocketTestPort{ close_on_attach: true }
	mut immediate := web_socket_link(mut ended)
	assert immediate.is_closed() && ended.slots.len == 0
}

fn test_socket_quota_terminates_and_drops_connecting_or_unclaimed_messages() {
	large := []u8{len: max_link_bytes}
	for outgoing in [true, false] {
		mut port := &SocketTestPort{ inline_close: true }
		mut link := web_socket_link(mut port)
		for _ in 0 .. 2 {
			if outgoing { link.send(large) } else { port.emit(.message, large) }
		}
		assert !link.is_closed()
		if outgoing { link.send([u8(1)]) } else { port.emit(.message, [u8(1)]) }
		assert link.is_closed() && port.closes == 1 && port.slots.len == 0
		assert link.pending_bytes == 0 && link.pending.len == 0 && link.buffered == 0
	}
	mut port := &SocketTestPort{ inline_close: true }
	mut link := web_socket_link(mut port)
	for _ in 0 .. 65536 { link.send([]u8{}) }
	assert !link.is_closed()
	link.send([]u8{})
	assert link.is_closed() && port.closes == 1 && port.sent.len == 0
}

fn test_socket_oversized_binary_frame_closes_an_already_open_transport() {
	oversize := []u8{len: max_link_bytes + 1}
	for outgoing in [true, false] {
		mut port := &SocketTestPort{ state: 1, inline_close: true }
		mut link := web_socket_link(mut port)
		log := socket_test_listen(mut link)
		if outgoing { link.send(oversize) } else { port.emit(.message, oversize) }
		assert link.is_closed() && log.closed == 1 && port.closes == 1
		assert log.received.len == 0 && port.sent.len == 0 && port.slots.len == 0
	}
}

fn test_socket_duplex_binding_exchange_without_a_listener_port() ! {
	mut caller := &SocketTestPort{ inline_close: true }
	mut provider := &SocketTestPort{ state: 1, inline_close: true }
	mut left := web_socket_link(mut caller)
	mut right := web_socket_link(mut provider)
	caller.transmit = fn [mut provider] (data []u8) {
		provider.emit(.message, data)
	}
	provider.transmit = fn [mut caller] (data []u8) {
		caller.emit(.message, data)
	}
	requests := socket_test_listen(mut right)
	replies := socket_test_listen(mut left)
	hold := '["H",1,"notes",1,"0123456789abcdef",[0,{"id":"demo"}],["local",{}]]'
	bound := '["b",[[1,[0],[[0,[0,["ready"]]]]]]]'
	left.send(encode_binary(decode_text(hold.bytes())!)!)
	assert requests.received.len == 0
	caller.emit(.open, '')
	assert encode_text(decode_binary(requests.received[0])!)!.bytestr() == hold
	right.send(encode_binary(decode_text(bound.bytes())!)!)
	assert encode_text(decode_binary(replies.received[0])!)!.bytestr() == bound
	left.send([u8(2), 1])
	assert encode_text(decode_binary(requests.received[1])!)!.bytestr() == '["R",1]'
	left.close()
	right.close()
	caller.transmit = none
	provider.transmit = none
	assert replies.closed == 1 && requests.closed == 1
	assert caller.slots.len == 0 && provider.slots.len == 0
}
