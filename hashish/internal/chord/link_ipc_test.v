module chord

struct IpcListeners {
	receive      fn (?[]u8) @[required]
	disconnected fn ()      @[required]
}

struct IpcTestPort {
mut:
	live          bool = true
	blocked       bool
	fail_send     bool
	fail_inline   bool
	end_on_attach bool
	end_on_detach bool
	token         u64
	listeners     map[u64]IpcListeners
	sent          [][]u8
	callbacks     []fn (bool)
	disconnects   int
	detaches      int
}

fn (p &IpcTestPort) connected() bool {
	return p.live
}

fn (mut p IpcTestPort) attach(receive fn (?[]u8), disconnected fn ()) u64 {
	id := p.token
	p.token++
	p.listeners[id] = IpcListeners{receive, disconnected}
	if p.end_on_attach { p.disconnect() }
	return id
}

fn (mut p IpcTestPort) detach(token u64) {
	listeners := p.listeners[token] or { panic('IPC token already removed') }
	p.listeners.delete(token)
	p.detaches++
	if p.end_on_detach {
		listeners.receive([u8(7)])
		listeners.disconnected()
	}
}

fn (mut p IpcTestPort) send(data []u8, complete fn (bool)) !bool {
	if p.fail_send { return error('IPC port unavailable') }
	p.sent << data.clone()
	p.callbacks << complete
	if p.fail_inline { complete(false) }
	return !p.blocked
}

fn (mut p IpcTestPort) disconnect() {
	p.live = false
	p.disconnects++
	for listeners in p.listeners.values() { listeners.disconnected() }
}

fn (p &IpcTestPort) dispatch(message ?[]u8) {
	for listeners in p.listeners.values() { listeners.receive(message) }
}

struct IpcTestLog {
mut:
	received [][]u8
	closed   int
}

fn ipc_listen(mut link ByteLink) &IpcTestLog {
	mut log := &IpcTestLog{}
	link.on_message(fn [mut log] (data []u8) {
		log.received << data.clone()
	})
	link.on_close(fn [mut log] () {
		log.closed++
	})
	return log
}

fn test_ipc_preserves_early_bytes_and_skips_application_messages() {
	mut port := &IpcTestPort{}
	mut link := ipc_link(mut port)
	assert port.listeners.len == 1
	mut first := [u8(1)]
	port.dispatch(first)
	first[0] = 9
	port.dispatch(none)
	port.dispatch([u8(2)])
	log := ipc_listen(mut link)
	port.dispatch(none)
	port.dispatch([u8(3)])
	port.dispatch([]u8{})
	assert log.received == [[u8(1)], [u8(2)], [u8(3)], []u8{}]
	assert log.closed == 0
	link.close()
	assert log.closed == 1
	assert port.listeners.len == 0
}

fn test_ipc_false_return_keeps_queued_sends_and_disconnects_once() {
	mut port := &IpcTestPort{ blocked: true }
	mut link := ipc_link(mut port)
	log := ipc_listen(mut link)
	link.send([u8(1)])
	link.send([u8(2)])
	assert port.sent == [[u8(1)], [u8(2)]]
	port.callbacks[0](true)
	assert log.closed == 0 && !link.is_closed()
	link.close()
	link.close()
	port.callbacks[1](false)
	link.send([u8(3)])
	assert port.disconnects == 1 && port.detaches == 1 && port.sent.len == 2
	assert port.listeners.len == 0 && log.closed == 1
	// A second wrapper gets an immediate close, with no new listeners.
	mut next := ipc_link(mut port)
	late := ipc_listen(mut next)
	assert next.is_closed() && late.closed == 1
	next.close()
	assert port.disconnects == 1 && port.token == 1
}

fn test_ipc_send_failures_and_remote_disconnect_end_once() {
	for failure in ['throw', 'callback', 'inline', 'remote'] {
		mut port := &IpcTestPort{ end_on_detach: true }
		mut link := ipc_link(mut port)
		log := ipc_listen(mut link)
		stale := port.listeners.values()[0]
		link.send([u8(1)])
		match failure {
			'throw' {
				port.fail_send = true
				link.send([u8(2)])
			}
			'callback' { port.callbacks[0](false) }
			'inline' {
				port.fail_inline = true
				link.send([u8(2)])
			}
			else { port.disconnect() }
		}
		assert link.is_closed(), failure
		assert port.listeners.len == 0 && port.detaches == 1, failure
		// The port owns its disconnect on remote close. Send failure only
		// detaches the affected link, even when the channel is still live.
		assert port.disconnects == int(failure == 'remote'), failure
		link.send([u8(3)])
		port.dispatch([u8(4)])
		stale.receive([u8(5)])
		stale.disconnected()
		port.callbacks[0](false)
		link.close()
		assert log.closed == 1 && log.received.len == 0, failure
		assert port.sent.len == 1 + int(failure == 'inline'), failure
		assert port.detaches == 1, failure
	}
}

fn test_ipc_close_during_queue_drain_and_notification_is_safe() {
	mut port := &IpcTestPort{}
	mut link := ipc_link(mut port)
	mut log := &IpcTestLog{}
	port.dispatch([u8(1)])
	port.dispatch([u8(2)])
	link.on_close(fn [mut log, mut port, mut link] () {
		log.closed++
		assert port.listeners.len == 0
		assert link.is_closed()
		link.send([u8(7)])
		link.close()
		// Closing the port inside this callback must prevent the outer
		// close from calling disconnect a second time.
		port.disconnect()
	})
	link.on_message(fn [mut log, mut link] (data []u8) {
		log.received << data.clone()
		link.close()
	})
	assert log.received == [[u8(1)]] && log.closed == 1
	assert port.sent.len == 0 && port.disconnects == 1 && port.detaches == 1
}

fn test_ipc_disconnect_during_listener_registration_detaches_returned_token() {
	mut port := &IpcTestPort{ end_on_attach: true }
	mut link := ipc_link(mut port)
	log := ipc_listen(mut link)
	assert link.is_closed() && log.closed == 1
	assert port.listeners.len == 0 && port.detaches == 1
	assert port.disconnects == 1
}

fn test_ipc_failure_detaches_only_its_own_listener_pair() {
	mut port := &IpcTestPort{}
	mut first := ipc_link(mut port)
	mut second := ipc_link(mut port)
	a := ipc_listen(mut first)
	b := ipc_listen(mut second)
	first.send([u8(1)])
	port.callbacks[0](false)
	assert port.listeners.len == 1 && port.connected()
	port.dispatch([u8(2)])
	assert a.closed == 1 && a.received.len == 0
	assert b.closed == 0 && b.received == [[u8(2)]]
	second.close()
	assert b.closed == 1 && port.listeners.len == 0
}

fn test_ipc_exit_racing_pending_echo_sends() {
	mut port := &IpcTestPort{}
	mut link := ipc_link(mut port)
	log := ipc_listen(mut link)
	link.send([u8(1), 2, 3])
	port.dispatch(port.sent[0])
	port.callbacks[0](true)
	assert log.received == [[u8(1), 2, 3]]
	link.send([u8(255)])
	for _ in 0 .. 20 { link.send([]u8{len: 1024}) }
	port.disconnect()
	for i in 1 .. port.callbacks.len { port.callbacks[i](false) }
	assert port.sent.len == 22 && port.listeners.len == 0
	assert log.received.len == 1 && log.closed == 1
}

fn test_ipc_queue_and_frame_limits_disconnect_transport() {
	large := []u8{len: max_link_bytes + 1}
	for direction in ['early', 'outgoing', 'incoming'] {
		mut port := &IpcTestPort{}
		mut link := ipc_link(mut port)
		if direction == 'early' {
			port.dispatch(large[..max_link_bytes])
			port.dispatch(large[..max_link_bytes])
			assert !link.is_closed()
			port.dispatch([u8(0)])
		}
		log := ipc_listen(mut link)
		if direction == 'outgoing' {
			link.send(large)
		} else if direction == 'incoming' {
			port.dispatch(large)
		}
		assert link.is_closed() && log.closed == 1, direction
		assert port.disconnects == 1 && port.detaches == 1
		assert port.sent.len == 0 && log.received.len == 0
	}
}
