module chord

import hashish.internal.contracts

// Port of packages/chord/src/link/ipc.ts. See docs/vroom/PI-LICENSE.
// Calls and callbacks run serially on the port owner's event loop.

// IpcPort binds one pair of listeners at a time per token. The owner
// passes none for an application message and a present byte array for
// link traffic, including zero-length frames. A successful send returns
// the port's readiness. False means the port already queued the message.
// A failed send returns an error or calls complete(false).
pub interface IpcPort {
	connected() bool
mut:
	attach(receive fn (?[]u8), disconnected fn ()) u64
	detach(token u64)
	send(data []u8, complete fn (bool)) !bool
	disconnect()
}

pub struct IpcLink {
	LinkEnd
mut:
	port  ?IpcPort
	token ?u64
}

// ipc_link listens immediately. LinkEnd buffers early traffic until its
// message listener is registered. An already disconnected port stays inert.
pub fn ipc_link(mut port IpcPort) &IpcLink {
	mut link := &IpcLink{}
	if !port.connected() {
		link.ended()
		return link
	}
	link.port = port
	token := port.attach(fn [mut link] (message ?[]u8) {
		if link.port == none { return }
		data := message or { return }
		if !link.deliver(data) { link.close() }
	}, fn [mut link] () {
		link.end_ipc()
	})
	// The port may synchronously deliver a disconnect during registration.
	if link.port == none {
		port.detach(token)
	} else {
		link.token = token
	}
	return link
}

// Clear the port before either external callback. A reentrant close, a
// stale listener or a send error still in flight then has no effect.
fn (mut link IpcLink) end_ipc() {
	mut port := link.port or { return }
	link.port = none
	if token := link.token { port.detach(token) }
	link.ended()
}

pub fn (mut link IpcLink) send(data []u8) {
	mut port := link.port or { return }
	if contracts.link_send(false, false, 0, 0, data.len) != 3 {
		link.close()
		return
	}
	port.send(data, fn [mut link] (ok bool) {
		if !ok { link.end_ipc() }
	}) or {
		link.end_ipc()
		return
	}
}

pub fn (mut link IpcLink) close() {
	mut port := link.port or { return }
	link.end_ipc()
	if port.connected() { port.disconnect() }
}
