module chord

import encoding.hex
import json2

struct TuiReference {
	revision string
	cases    []TuiTrace
	packets  []string
}

struct TuiTrace {
	name  string
	steps []TuiStep
}

struct TuiStep {
	event        TuiEvent
	columns      i64
	rows         i64
	observations []TuiObservation
}

struct TuiEvent {
	kind    string
	label   string
	message LauncherMessage
	request BridgeRequest
	socket  i64
	bytes   []u8
	data    string
	code    int
	abort   bool
	early   bool
}

struct TuiObservation {
	kind    string
	label   string
	columns i64
	rows    i64
	bytes   []u8
	data    string
	sent    SandboxMessage
	reply   LauncherMessage
}

struct TuiReplay {
mut:
	observations []TuiObservation
	links        map[i64]&RelayLink
	tokens       map[string]i64
}

fn (mut tape TuiReplay) perform(mut c SandboxChannel, mut t BridgeTerminal, event TuiEvent) ! {
	tape.observations = []TuiObservation{}
	label := event.label
	socket := event.socket
	abort := event.abort
	early := event.early
	match event.kind {
		'dispatch' { c.dispatch(event.message)! }
		'bind_input' {
			tape.tokens[label] = t.on_input(fn [mut tape, label] (data string) {
				tape.observations << TuiObservation{ kind: 'input', label: label, data: data }
			})!
		}
		'bind_resize' {
			tape.tokens[label] = t.on_resize(fn [mut tape, t, label] () {
				tape.observations << TuiObservation{
					kind:    'resize'
					label:   label
					columns: t.columns()
					rows:    t.rows()
				}
			})!
		}
		'remove' { t.remove(tape.tokens[label]) }
		'write' { t.write(event.data)! }
		'outdated' { c.outdated() }
		'exit' { c.exit(event.code) }
		'request' {
			c.request(event.request, fn [mut tape, label] (answer LauncherMessage) {
				tape.observations << TuiObservation{ kind: 'settle', label: label, reply: answer }
			})!
		}
		'open' {
			tape.links[socket] = c.open_socket(
				opened:   fn [mut tape, label, socket, early, abort] () {
					tape.observations << TuiObservation{ kind: 'opened', label: label }
					mut current := tape.links[socket] or { panic('Missing test relay') }
					if early { current.send([u8(20)]) }
					if abort { current.close() }
				}
				received: fn [mut tape, label] () {
					tape.observations << TuiObservation{ kind: 'received', label: label }
				}
			)!
		}
		else {
			mut link := tape.links[socket] or { return error('Missing test relay') }
			match event.kind {
				'send' { link.send(event.bytes) }
				'close' { link.close() }
				'listen' {
					link.on_message(fn [mut tape, label, abort, mut link] (data []u8) {
						tape.observations << TuiObservation{ kind: 'deliver', label: label, bytes: data }
						if abort { link.close() }
					})
				}
				'watch' {
					link.on_close(fn [mut tape, label] () {
						tape.observations << TuiObservation{ kind: 'closed', label: label }
					})
				}
				else { return error('Unknown fixture event') }
			}
		}
	}
}

// The pinned JS replay awaits one promise turn after each dispatch. Compare
// every bridge send, callback, resolved reply and terminal size in order.
fn test_terminal_channel_pinned_events_and_callbacks() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-tui-channel.json').to_string()
	fixture := json2.decode[TuiReference](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.cases.len == 8 && fixture.packets.len == 40
	mut events := 0
	mut observations := 0
	mut writes := 0
	for trace in fixture.cases {
		mut tape := &TuiReplay{}
		mut channel := sandbox_channel(BridgeStart{ base: 'v1', columns: 80, rows: 24, mode: .dark, colors: .palette256, locales: ['en'] }, fn [mut tape] (sent SandboxMessage) {
			tape.observations << TuiObservation{ kind: 'send', sent: sent }
		})!
		mut terminal := bridge_terminal(mut channel)!
		mut reader := FrameReader{}
		for i, step in trace.steps {
			label := '${trace.name} step ${i} ${step.event.kind}'
			tape.perform(mut channel, mut terminal, step.event)!
			assert terminal.columns() == step.columns && terminal.rows() == step.rows, label
			same := tape.observations == step.observations
			assert same, label
			for effect in tape.observations {
				if effect.kind != 'send' { continue }
				packet := sandbox_frame(effect.sent)!
				assert hex.encode(packet) == fixture.packets[writes], label
				decoded := reader.push(packet)!
				roundtrip := decoded.len == 1 && decoded[0] == effect.sent
				assert roundtrip, label
				writes++
			}
			events++
			observations += tape.observations.len
		}
		reader.finish()!
		assert channel.sockets.len == 0 && channel.replies.len == 0, trace.name
	}
	assert events == 123 && observations == 91 && writes == 40
}
