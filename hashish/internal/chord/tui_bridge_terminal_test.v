module chord

struct TuiJournal {
mut:
	sent  []SandboxMessage
	sizes []i64
	seen  []string
	ended int
}

fn test_terminal_updates_dimensions_before_listener_and_allows_removal() ! {
	mut log := &TuiJournal{}
	mut c := sandbox_channel(BridgeStart{ columns: 80, rows: 24 }, fn [mut log] (m SandboxMessage) {
		log.sent << m
	})!
	mut t := bridge_terminal(mut c)!
	assert t.columns() == 80 && t.rows() == 24
	token := t.on_resize(fn [t, mut log] () {
		log.sizes << t.columns()
		log.sizes << t.rows()
	})!
	t.on_input(fn [mut log] (data string) {
		log.seen << data
	})!
	c.dispatch(kind: 'resize', columns: 132, rows: 40)!
	t.remove(token)
	t.remove(token)
	c.dispatch(kind: 'resize', columns: 56, rows: 12)!
	c.dispatch(kind: 'input', data: 'test')!
	assert log.sizes == [i64(132), 40]
	assert t.columns() == 56 && t.rows() == 12
	assert c.start.columns == 80 && c.start.rows == 24
	assert log.seen == ['test']
	t.write('x'.repeat(frame_units - 1) + '🙂')!
	assert log.sent.len == 2 && log.sent[0].data.len == frame_units - 1 && log.sent[1].data == '🙂'
}

fn test_terminal_relay_orders_synchronous_redispatch_and_releases_buffers() ! {
	mut log := &TuiJournal{}
	mut c := sandbox_channel(BridgeStart{ columns: 80, rows: 24 }, fn [mut log] (m SandboxMessage) {
		log.sent << m
	})!
	mut link := c.open_socket(opened: fn () {}, received: fn () {})!
	link.on_close(fn [mut log] () { log.ended++ })
	mut bytes := [u8(1)]
	link.send(bytes)
	bytes[0] = 2
	c.dispatch(kind: 'socket_message', socket: 1, bytes: bytes)!
	bytes[0] = 3
	c.dispatch(kind: 'socket_opened', socket: 1)!
	assert log.sent.len == 2 && log.sent[1].bytes == [u8(1)]
	link.on_message(fn [mut log] (data []u8) {
		log.seen << data[0].str()
	})
	assert log.seen == ['2']
	link.close()
	link.close()
	assert log.ended == 1 && link.is_closed()
	assert c.sockets.len == 0
	assert log.sent.len == 3 && log.sent[2].kind == 'socket_close'
}

fn test_terminal_disconnect_cancels_requests_and_closes_every_link_once() ! {
	mut log := &TuiJournal{}
	mut c := sandbox_channel(BridgeStart{ columns: 80, rows: 24 }, fn [mut log] (sent SandboxMessage) {
		log.sent << sent
	})!
	c.on_input(fn [mut log] (text string) { log.seen << text })!
	for i in 0 .. max_bridge_sockets {
		mut relay := c.open_socket(opened: fn () {}, received: fn () {})!
		relay.on_close(fn [mut log] () { log.ended++ })
		relay.send([u8(i)])
	}
	if _ := c.open_socket(opened: fn () {}, received: fn () {}) {
		assert false
	}
	for _ in 0 .. 2 {
		c.request(BridgeRequest{ kind: 'base' }, fn [mut log, mut c] (m LauncherMessage) {
			log.seen << m.kind
			c.disconnect()
		})!
	}
	c.disconnect()
	c.disconnect()
	c.dispatch(kind: 'input', data: 'unused')!
	c.dispatch(kind: 'reply', id: max_bridge_sockets + 1)!
	c.outdated()
	c.exit(2)
	assert log.ended == max_bridge_sockets
	assert log.seen == ['refused', 'refused']
	assert c.replies.len == 0 && c.sockets.len == 0 && c.inputs.len == 0
	assert log.sent.len == max_bridge_sockets + 2
	if _ := c.on_input(fn (_ string) {}) {
		assert false
	}
	if _ := c.open_socket(opened: fn () {}, received: fn () {}) {
		assert false
	}
	c.write('closed') or { return }
	assert false
}

fn test_terminal_rejects_unrepresentable_requests_before_assigning_an_id() ! {
	mut log := &TuiJournal{}
	mut c := sandbox_channel(BridgeStart{ columns: 80, rows: 24 }, fn [mut log] (sent SandboxMessage) {
		log.sent << sent
	})!
	for request in [BridgeRequest{ kind: 'bad' },
		BridgeRequest{ kind: 'copy', text: '\x01'.repeat(max_pipe_header / 5) },
		BridgeRequest{ kind: 'open', url: [u8(0xfe)].bytestr() }] {
		if _ := c.request(request, fn (_ LauncherMessage) {}) {
			assert false
		}
	}
	assert c.serial == 0 && c.replies.len == 0 && log.sent.len == 0
	id := c.request(BridgeRequest{ kind: 'base' }, fn [mut c, mut log] (m LauncherMessage) {
		log.seen << m.kind
		c.dispatch(m) or { panic(err) }
	})!
	c.dispatch(kind: 'refused', id: id, message: 'no')!
	assert id == 1 && c.replies.len == 0 && log.seen == ['refused']
	c.serial = binary_max_integer
	if _ := c.request(BridgeRequest{ kind: 'base' }, fn (_ LauncherMessage) {}) {
		assert false
	}
	assert c.serial == binary_max_integer && log.sent.len == 1
}

fn test_terminal_queue_overflow_releases_pending_data_and_signals_close() ! {
	mut c := sandbox_channel(BridgeStart{ columns: 80, rows: 24 }, fn (_ SandboxMessage) {})!
	mut link := c.open_socket(opened: fn () {}, received: fn () {})!
	chunk := []u8{len: max_link_bytes}
	link.send(chunk)
	link.send(chunk)
	assert !link.is_closed()
	link.send([u8(1)])
	assert link.is_closed() && link.pending.len == 0 && link.pending_bytes == 0
	mut inbound := c.open_socket(opened: fn () {}, received: fn () {})!
	c.dispatch(kind: 'socket_message', socket: 2, bytes: []u8{len: max_link_bytes + 1})!
	assert inbound.is_closed() && c.sockets.len == 0
}

fn test_terminal_dispatch_removal_and_invalid_resize_leave_live_state_consistent() ! {
	mut c := sandbox_channel(BridgeStart{ columns: 80, rows: 24 }, fn (_ SandboxMessage) {})!
	mut t := bridge_terminal(mut c)!
	mut log := &TuiJournal{}
	first := t.on_input(fn [mut log, mut c] (data string) {
		log.seen << data
		c.remove(log.sizes[0])
	})!
	second := t.on_input(fn [mut log] (_ string) {
		log.seen << 'removed'
	})!
	log.sizes << second
	c.dispatch(kind: 'input', data: 'ok')!
	assert log.seen == ['ok']
	t.remove(first)
	c.dispatch(kind: 'resize', columns: 0, rows: 7) or {
		assert t.columns() == 80 && t.rows() == 24
		return
	}
	assert false
}

fn test_terminal_subscription_and_request_quotas_recover_on_release() ! {
	mut c := sandbox_channel(BridgeStart{ columns: 80, rows: 24 }, fn (_ SandboxMessage) {})!
	for _ in 0 .. max_bridge_subscriptions {
		c.on_input(fn (_ string) {})!
		c.request(BridgeRequest{ kind: 'base' }, fn (_ LauncherMessage) {})!
	}
	if _ := c.on_resize(fn (_ i64, _ i64) {}) {
		assert false
	}
	if _ := c.request(BridgeRequest{ kind: 'base' }, fn (_ LauncherMessage) {}) {
		assert false
	}
	c.remove(1)
	c.dispatch(kind: 'reply', id: 1)!
	token := c.on_resize(fn (_ i64, _ i64) {})!
	id := c.request(BridgeRequest{ kind: 'base' }, fn (_ LauncherMessage) {})!
	assert token == max_bridge_subscriptions + 1 && id == token
	c.disconnect()
	assert c.replies.len == 0 && c.inputs.len == 0 && c.resizes.len == 0
}
