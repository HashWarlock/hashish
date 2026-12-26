module chord

import hashish.internal.contracts

// Binary transport adapter from Pi packages/chord/src/link/websocket.ts.
// See docs/vroom/PI-LICENSE. The owner provides and serializes the socket.
// This module does not open a connection or start an event loop.
pub enum WebSocketEvent {
	open
	message
	error
	close
}

// Only binary message data is accepted. Use a string for a text frame or
// unsupported payload, and an empty string for open, error and close events.
pub type WebSocketData = []u8 | string

// ready_state follows the WebSocket API (0 connecting, 1 open, 2 closing,
// 3 closed). Registration returns a nonnegative token local to the event.
// Removing a missing listener, including token -1, must be a no-op.
pub interface WebSocketLike {
	ready_state() int
mut:
	set_binary_type(value string)
	add_listener(event WebSocketEvent, listener fn (WebSocketData)) int
	remove_listener(event WebSocketEvent, token int)
	send(data []u8) !
	close()
}

@[noinit]
pub struct WebSocketLink {
	LinkEnd
mut:
	socket        ?WebSocketLike
	tokens        map[WebSocketEvent]int
	connecting    bool
	pending       [][]u8
	pending_bytes int
	stopped       bool
	detached      bool
}

// web_socket_link adapts an existing socket. Each send maps to one frame.
// While connecting, retain owned messages within the shared link quotas.
pub fn web_socket_link(mut socket WebSocketLike) &WebSocketLink {
	state := socket.ready_state()
	mut link := &WebSocketLink{ connecting: state == 0 }
	if state !in [0, 1] {
		link.stopped = true
		link.detached = true
		link.ended()
		return link
	}
	link.socket = socket
	socket.set_binary_type('arraybuffer')
	for event in [WebSocketEvent.open, .message, .close, .error] {
		if event == .open && !link.connecting {
			continue
		}
		token := socket.add_listener(event, fn [mut link, event] (data WebSocketData) {
			link.socket_event(event, data)
		})
		// Registration can itself deliver an event on a synchronous adapter.
		if link.detached || (link.stopped && event in [.open, .message]) {
			socket.remove_listener(event, token)
			if link.detached {
				break
			}
		} else {
			link.tokens[event] = token
		}
	}
	return link
}

fn (mut s WebSocketLink) socket_event(event WebSocketEvent, data WebSocketData) {
	if s.detached || (s.stopped && event != .close) {
		return
	}
	match event {
		.open {
			// Detach the pending batch before invoking socket.send. It may
			// synchronously deliver a message, send again or end the link.
			s.connecting = false
			mut queued := [][]u8{}
			queued, s.pending = s.pending, queued
			s.pending_bytes = 0
			for frame in queued {
				if s.stopped {
					break
				}
				s.send(frame)
			}
		}
		.message {
			if data is []u8 {
				if !s.deliver(data) {
					s.close()
				}
			} else {
				s.close()
			}
		}
		.error {
			s.socket_end()
		}
		.close {
			mut socket := s.socket or { return }
			s.detached = true
			socket.remove_listener(.close, s.tokens[.close] or { -1 })
			socket.remove_listener(.error, s.tokens[.error] or { -1 })
			s.socket_end()
			s.socket = none
			s.tokens.clear()
		}
	}
}

pub fn (mut s WebSocketLink) send(data []u8) {
	action := contracts.link_send(s.stopped || s.detached, s.connecting, s.pending.len,
		s.pending_bytes, data.len)
	if action == 0 { return }
	if action == 1 {
		s.close()
		return
	}
	if action == 2 {
		// Restrict spare capacity before cloning a reusable caller buffer.
		s.pending << data[..data.len].clone()
		s.pending_bytes += data.len
		return
	}
	mut socket := s.socket or { return }
	socket.send(data) or { s.close() }
}

pub fn (mut s WebSocketLink) close() {
	if s.stopped || s.detached {
		return
	}
	mut socket := s.socket or { return }
	s.socket_end()
	socket.close()
}

fn (mut s WebSocketLink) socket_end() {
	if s.stopped {
		return
	}
	mut socket := s.socket or { return }
	s.stopped = true
	s.connecting = false
	s.pending = [][]u8{}
	s.pending_bytes = 0
	socket.remove_listener(.open, s.tokens[.open] or { -1 })
	socket.remove_listener(.message, s.tokens[.message] or { -1 })
	// Keep close and error handled until the socket itself closes. Closing a
	// connecting socket can trigger a late error before the close notification.
	s.ended()
}
