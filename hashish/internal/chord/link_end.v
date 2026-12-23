module chord

// Port of packages/chord/src/link/link.ts. See docs/vroom/PI-LICENSE.
// Calls and callbacks for one transport run serially on its owner's loop.
import hashish.internal.contracts

// ByteLink carries complete messages. Registration replaces the previous
// listener. Either side may close during a callback.
pub interface ByteLink {
mut:
	send(data []u8)
	on_message(listener fn ([]u8))
	close()
	on_close(listener fn ())
}

fn link_can_enqueue(count int, bytes int, size int) bool {
	return contracts.link_queue_room(count, bytes, size)
}

// Common listener storage for memory, IPC and WebSocket adapters.
pub struct LinkEnd {
mut:
	terminated bool
	receiver   ?fn ([]u8)
	closer     ?fn ()
	waiting    [][]u8
	buffered   int
}

pub fn (e &LinkEnd) is_closed() bool {
	return e.terminated
}

pub fn (mut e LinkEnd) on_message(listener fn ([]u8)) {
	if e.terminated { return }
	e.receiver = listener
	if e.waiting.len == 0 { return }
	// Detach the backlog before calling user code. A replacement listener
	// applies to new arrivals. The snapshot goes to the registering listener.
	mut pending := [][]u8{}
	pending, e.waiting = e.waiting, pending
	e.buffered = 0
	for i in 0 .. pending.len {
		if e.terminated { return }
		message := pending[i]
		pending[i] = []u8{}
		listener(message)
	}
}

pub fn (mut e LinkEnd) on_close(listener fn ()) {
	if e.terminated {
		listener()
		return
	}
	e.closer = listener
}

// A rejected message asks the transport to close. Calls after termination
// are inert, including callbacks still in flight when a port was detached.
fn (mut e LinkEnd) deliver(data []u8) bool {
	if e.terminated { return true }
	if data.len > max_link_bytes { return false }
	if listener := e.receiver {
		listener(data)
		return true
	}
	if !link_can_enqueue(e.waiting.len, e.buffered, data.len) { return false }
	e.waiting << data[..data.len].clone()
	e.buffered += data.len
	return true
}

fn (mut e LinkEnd) ended() {
	if e.terminated { return }
	listener := e.closer
	e.terminated = true
	e.receiver = none
	e.closer = none
	e.waiting = [][]u8{}
	e.buffered = 0
	if cb := listener { cb() }
}
