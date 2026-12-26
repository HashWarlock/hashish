module chord

// Port of packages/chord/src/tui/channel.ts (MIT, docs/vroom/PI-LICENSE).
// Calls are serialized on the owner's loop. The transport takes only inert
// SandboxMessages. It is responsible for authorizing each requested action.
import encoding.utf8
import hashish.internal.contracts

pub struct BridgeStart {
pub:
	base     string
	combined string
	columns  i64
	rows     i64
	colors   ColorDepth
	mode     ThemeMode
	locales  []string
}

pub struct RelayEvents {
pub:
	opened   fn () @[required]
	received fn () @[required]
}

const max_bridge_subscriptions = 256
const max_bridge_sockets = 8

@[heap; noinit]
pub struct SandboxChannel {
pub:
	start BridgeStart
mut:
	emit         fn (SandboxMessage) @[required]
	serial       i64
	closed       bool
	replies      map[i64]fn (LauncherMessage)
	sockets      map[i64]&RelayLink
	inputs       map[i64]fn (string)
	resizes      map[i64]fn (i64, i64)
	subscription i64
}

pub fn sandbox_channel(start BridgeStart, send fn (SandboxMessage)) !&SandboxChannel {
	if start.columns <= 0 || start.rows <= 0 || start.columns > binary_max_integer
		|| start.rows > binary_max_integer {
		return error('Invalid terminal dimensions')
	}
	return &SandboxChannel{
		start: BridgeStart{ ...start, locales: start.locales.clone() }
		emit:  send
	}
}

fn (mut c SandboxChannel) next_id() !i64 {
	if c.closed { return error('Terminal channel closed') }
	if c.serial == binary_max_integer { return error('Terminal identifier limit') }
	c.serial++
	return c.serial
}

// A reply, refusal or attachment consumes the ID before the callback runs.
// No request opens a file, copies data or executes a script in this module.
pub fn (mut c SandboxChannel) request(request BridgeRequest, complete fn (LauncherMessage)) !i64 {
	if c.replies.len >= max_bridge_subscriptions { return error('Too many terminal requests') }
	// Validate encoded size before installing a waiter or consuming its ID.
	if c.closed || c.serial == binary_max_integer { return error('Terminal unavailable') }
	message := SandboxMessage{ kind: 'request', id: c.serial + 1, request: request }
	sandbox_frame(message)!
	id := c.next_id()!
	c.replies[id] = complete
	c.emit(message)
	return id
}

// Subscribe with unique tokens. Removing a listener while an earlier one is
// running prevents its call, even for the current dispatch.
fn (mut c SandboxChannel) next_subscription() !i64 {
	if c.closed { return error('Terminal channel closed') }
	if c.subscription == binary_max_integer || c.inputs.len + c.resizes.len >= max_bridge_subscriptions {
		return error('Terminal subscription limit')
	}
	c.subscription++
	return c.subscription
}

pub fn (mut c SandboxChannel) on_input(listener fn (string)) !i64 {
	id := c.next_subscription()!
	c.inputs[id] = listener
	return id
}

pub fn (mut c SandboxChannel) on_resize(listener fn (i64, i64)) !i64 {
	id := c.next_subscription()!
	c.resizes[id] = listener
	return id
}

pub fn (mut c SandboxChannel) remove(token i64) {
	c.inputs.delete(token)
	c.resizes.delete(token)
}

pub fn (mut c SandboxChannel) dispatch(message LauncherMessage) ! {
	if c.closed { return }
	match message.kind {
		'input' {
			if message.data.len > max_pipe_frame || !utf8.validate_str(message.data) {
				return error('Invalid terminal input')
			}
			for id in c.inputs.keys() {
				if notify := c.inputs[id] { notify(message.data) }
			}
		}
		'resize' {
			if message.columns <= 0 || message.rows <= 0 || message.columns > binary_max_integer
				|| message.rows > binary_max_integer {
				return error('Invalid terminal dimensions')
			}
			for id in c.resizes.keys() {
				if notify := c.resizes[id] { notify(message.columns, message.rows) }
			}
		}
		'socket_opened', 'socket_message', 'socket_closed' {
			mut link := c.sockets[message.socket] or { return }
			match message.kind {
				'socket_opened' { link.opened() }
				'socket_message' { link.received(message.bytes) }
				else { link.dropped() }
			}
		}
		'reply', 'attached', 'refused' {
			complete := c.replies[message.id] or { return }
			c.replies.delete(message.id)
			complete(message)
		}
		else { return error('Unknown launcher message') }
	}
}

// The trusted launcher must still filter each frame before writing it.
pub fn (c &SandboxChannel) write(data string) ! {
	if c.closed { return error('Terminal channel closed') }
	if data.len > max_pipe_frame { return error('Terminal write too large') }
	for frame in split_frames(data)! {
		if c.closed { return error('Terminal channel closed') }
		c.emit(SandboxMessage{ kind: 'write', data: frame })
	}
}

pub fn (c &SandboxChannel) outdated() {
	if c.closed { return }
	c.emit(SandboxMessage{ kind: 'outdated' })
}

pub fn (c &SandboxChannel) exit(code int) {
	if c.closed { return }
	c.emit(SandboxMessage{ kind: 'exit', code: code })
}

pub fn (mut c SandboxChannel) open_socket(events RelayEvents) !&RelayLink {
	if c.sockets.len >= max_bridge_sockets { return error('Too many terminal sockets') }
	id := c.next_id()!
	mut link := &RelayLink{
		socket: id
		owner:  c
		events: events
	}
	c.sockets[id] = link
	c.emit(SandboxMessage{ kind: 'socket_open', socket: id })
	return link
}

// A ByteLink for a socket held by the launcher. LinkEnd owns the receive
// backlog and close notification. Pending sends use the same bounded queue.
@[noinit]
pub struct RelayLink {
	LinkEnd
	socket i64
mut:
	owner         ?&SandboxChannel
	events        ?RelayEvents
	connecting    bool = true
	closing       bool
	pending       [][]u8
	pending_bytes int
}

pub fn (mut link RelayLink) send(data []u8) {
	action := contracts.link_send(link.closing || link.is_closed(), link.connecting,
		link.pending.len, link.pending_bytes, data.len)
	if action == 0 { return }
	if action == 1 {
		link.close()
		return
	}
	if action == 2 {
		link.pending << data[..data.len].clone()
		link.pending_bytes += data.len
		return
	}
	c := link.owner or { return }
	if c.closed { return }
	c.emit(SandboxMessage{ kind: 'socket_send', socket: link.socket, bytes: data })
}

pub fn (mut link RelayLink) close() {
	if link.closing || link.is_closed() { return }
	link.closing = true
	c := link.owner or { return }
	if !c.closed { c.emit(SandboxMessage{ kind: 'socket_close', socket: link.socket }) }
	link.dropped()
}

fn (mut link RelayLink) opened() {
	if link.closing { return }
	events := link.events or { return }
	mut queued := [][]u8{}
	queued, link.pending = link.pending, queued
	link.connecting = false
	link.pending_bytes = 0
	events.opened()
	for data in queued {
		if link.is_closed() { break }
		link.send(data)
	}
}

fn (mut link RelayLink) received(data []u8) {
	if link.closing { return }
	events := link.events or { return }
	events.received()
	if !link.deliver(data) { link.close() }
}

fn (mut link RelayLink) dropped() {
	mut c := link.owner or { return }
	c.sockets.delete(link.socket)
	link.owner = none
	link.events = none
	link.pending = [][]u8{}
	link.pending_bytes = 0
	link.ended()
}

// Explicit native cleanup on launcher loss. No more bridge writes are
// possible. Clear state before notifying owners, which may re-enter.
pub fn (mut c SandboxChannel) disconnect() {
	if c.closed { return }
	c.closed = true
	c.inputs.clear()
	c.resizes.clear()
	for socket in c.sockets.keys() {
		mut link := c.sockets[socket] or { continue }
		link.dropped()
	}
	for id in c.replies.keys() {
		complete := c.replies[id] or { continue }
		c.replies.delete(id)
		complete(LauncherMessage{ kind: 'refused', id: id, message: 'Terminal channel closed' })
	}
}
