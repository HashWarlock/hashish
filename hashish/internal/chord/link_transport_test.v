module chord

// Replay observed Pi events using the native adapters. Compare at every
// operation boundary so a correct event in the wrong turn still fails.
import encoding.hex
import json2

struct TransportCorpus {
	revision string
	cases    []TransportTrace
}

struct TransportTrace {
	name  string
	kind  string
	steps []TransportOp
}

struct TransportOp {
	op     string
	events []string
}

struct TransportLog {
mut:
	items   []string
	outcome string
}

struct TracePort {
mut:
	log     &TransportLog
	online  bool
	receive ?fn (?[]u8)
	drop    ?fn ()
	writes  []fn (bool)
}

fn (p &TracePort) connected() bool { return p.online }

fn (mut p TracePort) attach(receive fn (?[]u8), disconnected fn ()) u64 {
	p.log.items << ['listen/message', 'listen/disconnect']
	p.receive = receive
	p.drop = disconnected
	return 6
}

fn (mut p TracePort) detach(token u64) {
	assert token == 6
	p.log.items << ['remove/message', 'remove/disconnect']
	p.receive = none
	p.drop = none
}

fn (mut p TracePort) send(data []u8, complete fn (bool)) !bool {
	p.log.items << 'send/' + hex.encode(data)
	if p.log.outcome == 'throw' { return error('Synthetic send failure') }
	p.writes << complete
	return p.log.outcome != 'blocked'
}

fn (mut p TracePort) disconnect() {
	assert p.online
	p.log.items << 'disconnect'
	p.online = false
	if cb := p.drop { cb() }
}

fn (mut p TracePort) input(op string, arg string) ! {
	match op {
		'callback' {
			complete := p.writes.pop_left()
			complete(arg == 'ok')
		}
		'receive', 'other' {
			if cb := p.receive {
				if op == 'receive' { cb(hex.decode(arg)!) } else { cb(none) }
			}
		}
		'peer' {
			p.online = false
			if cb := p.drop { cb() }
		}
		else { return error('Unhandled IPC operation') }
	}
}

struct TraceSocket {
mut:
	log      &TransportLog
	state    int
	handlers map[WebSocketEvent]fn (WebSocketData)
}

fn (s &TraceSocket) ready_state() int { return s.state }

fn (mut s TraceSocket) set_binary_type(value string) {
	s.log.items << 'binary/' + value
}

fn (mut s TraceSocket) add_listener(event WebSocketEvent, listener fn (WebSocketData)) int {
	assert event !in s.handlers
	s.handlers[event] = listener
	s.log.items << 'listen/' + event.str()
	return int(event)
}

fn (mut s TraceSocket) remove_listener(event WebSocketEvent, token int) {
	assert token == int(event) || (event == .open && token == -1 && event !in s.handlers)
	s.handlers.delete(event)
	s.log.items << 'remove/' + event.str()
}

fn (mut s TraceSocket) send(data []u8) ! {
	s.log.items << 'send/' + hex.encode(data)
	if s.log.outcome == 'throw' { return error('Synthetic send failure') }
}

fn (mut s TraceSocket) close() {
	s.log.items << 'close'
	s.state = 3
}

fn (mut s TraceSocket) input(op string, arg string) ! {
	event := match op {
		'open' {
			s.state = 1
			s.log.outcome = arg
			WebSocketEvent.open
		}
		'receive', 'other' { WebSocketEvent.message }
		'error' { WebSocketEvent.error }
		'peer' {
			s.state = 3
			WebSocketEvent.close
		}
		else { return error('Unhandled WebSocket operation') }
	}
	cb := s.handlers[event] or { return }
	if op == 'receive' { cb(hex.decode(arg)!) } else { cb('') }
}

fn trace_terminate(mut target ByteLink) {
	if mut target is TellingLink {
		target.end()
	} else {
		assert false
	}
}

fn trace_register(mut target ByteLink, mut log TransportLog, side string, arg string, messages bool) {
	if messages {
		target.on_message(fn [mut target, mut log, side, arg] (data []u8) {
			log.items << 'message/' + side + '/' + hex.encode(data)
			if arg == 'close' { target.close() }
		})
	} else {
		target.on_close(fn [mut target, mut log, side, arg] () {
			log.items << 'closed/' + side
			if arg == 'close' { target.close() }
			if arg == 'end' { trace_terminate(mut target) }
		})
	}
}

fn replay_transport(trace TransportTrace) ! {
	mut log := &TransportLog{}
	mut inner, mut peer := memory_link_pair()
	mut port := &TracePort{ log: log }
	mut socket := &TraceSocket{ log: log }
	mut current := ByteLink(inner)
	for i, step in trace.steps {
		fields := step.op.split('/')
		op := fields[0]
		side := fields[1] or { '' }
		arg := fields[2] or { '' }
		mut target := if side == 'b' { ByteLink(peer) } else { current }
		match op {
			'init' {
				assert i == 0
				match trace.kind {
					'memory' {}
					'telling' {
						current = telling_link(mut inner, TellingLinkEvents{
							link_lost:   fn [mut log] () { log.items << 'lost' }
							link_closed: fn [mut log] () { log.items << 'peer' }
						})
					}
					'ipc' {
						port.online = side == 'open'
						current = ipc_link(mut port)
					}
					'websocket' {
						socket.state = ['connecting', 'open', 'closing', 'closed'].index(side)
						current = web_socket_link(mut socket)
					}
					else { return error('Unexpected transport type') }
				}
			}
			'messages', 'closes' { trace_register(mut target, mut log, side, arg, op == 'messages') }
			'send' {
				log.outcome = fields[3] or { '' }
				target.send(hex.decode(arg)!)
			}
			'close' { target.close() }
			'end' { trace_terminate(mut target) }
			'flush' {
				inner.pump(4096)
				assert inner.pending() == 0
			}
			else {
				if trace.kind == 'ipc' {
					port.input(op, side)!
				} else if trace.kind == 'websocket' {
					socket.input(op, side)!
				} else {
					return error('Unknown pair operation')
				}
			}
		}
		assert log.items == step.events, trace.kind + '/' + trace.name + '/' + i.str() + ' ' + step.op
		log.items.clear()
	}
	assert port.receive == none && port.drop == none && socket.handlers.len == 0
	if trace.kind in ['memory', 'telling'] {
		assert inner.is_closed() && peer.is_closed() && inner.pending() == 0
	}
}

fn test_pinned_link_transports() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-transports.json').to_string()
	reference := json2.decode[TransportCorpus](raw, strict: true)!
	assert reference.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert reference.cases.len == 89
	mut steps := 0
	mut events := 0
	for item in reference.cases {
		replay_transport(item)!
		steps += item.steps.len
		for step in item.steps { events += step.events.len }
	}
	assert steps == 1399 && events == 801
}
