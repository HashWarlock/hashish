module roombridge

import json2
import time

struct VisitInput {
	kind  string
	wire  string
	value string
}

struct VisitReply {
	step       int
	kind       string
	version    int
	sequence   i64
	appearance string
	preference string
}

struct VisitEnvelope {
	channel string
	message VisitReply
}

struct VisitHook {
	step     int
	hook     string
	kind     string
	sequence i64
}

struct VisitTrace {
	label   string
	painted bool
	metrics bool
	events  []VisitInput
	answers []VisitReply
	heard   []VisitHook
}

struct Visits {
	revision string
	checks   []string
	sessions []VisitTrace
}

fn visit_binding() Binding {
	return Binding{
		principal: 'sha256:' + 'b'.repeat(64)
		product:   'orders'
		room:      '00000000-0000-0000-0000-000000000010'
		origin:    'https://shell.test'
		authorize: fn (_ string, _ string, _ string, _ string) i64 {
			return time.now().unix_milli() + 60000
		}
	}
}

fn replay_visit(trace VisitTrace) ! {
	b := visit_binding()
	p := if trace.metrics { new_page(b)! } else { new_signal_page(b)! }
	defer { p.close() }
	mut replies := []VisitReply{}
	mut hooks := []VisitHook{}
	mut rendered := trace.painted
	for i, event in trace.events {
		n := i + 1
		mut outbound := ''
		if p.lease.closed {
			// Late frame and message events cannot reopen the stopped page.
			if _ := p.frame(true) {
				assert false
			}
			if _ := p.receive(b.origin, true, event.wire) {
				assert false
			}
			if _ := p.set_appearance('light') {
				assert false
			}
			continue
		}
		match event.kind {
			'arrive' { outbound = p.arrive('system')! }
			'paint' { rendered = true }
			'frame' { outbound = p.frame(rendered)! }
			'appearance' { outbound = p.set_appearance(event.value)! }
			'message' {
				wire := json2.decode[VisitEnvelope](event.wire)!.message
				got := p.receive(b.origin, true, event.wire)!
				assert got.status in ['take', 'ignore'], event.wire
				if got.metrics != '' { hooks << VisitHook{n, 'values', wire.kind, wire.sequence} }
				if got.answered { hooks << VisitHook{n, 'hello', wire.kind, wire.sequence} }
				if got.capability != '' {
					hooks << VisitHook{n, 'capability', got.capability, wire.sequence}
				}
				outbound = got.outbound
			}
			'hide' {
				p.hide()!
				assert !p.state.open && p.state.hidden && !p.state.owed
				hooks << VisitHook{ step: n, hook: 'ended' }
			}
			'restore' { outbound = p.restore()! }
			'stop' {
				outbound = p.stop()!
				assert p.lease.closed && !p.state.owed
				hooks << VisitHook{ step: n, hook: 'ended' }
			}
			else { return error('Unexpected page event') }
		}
		if outbound != '' {
			answer := json2.decode[VisitEnvelope](outbound)!
			assert answer.channel == 'pi-host'
			replies << VisitReply{ ...answer.message, step: n }
		}
	}
	assert replies == trace.answers, trace.label
	assert hooks == trace.heard, trace.label
}

fn test_pinned_handshake_visits() ! {
	source := $embed_file('@VMODROOT/hashish/internal/roombridge/testdata/pi-visits.json').to_string()
	pi := json2.decode[Visits](source)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.checks.len == 12 && pi.sessions.len == 13
	mut events := 0
	mut replies := 0
	mut heard := 0
	for t in pi.sessions {
		replay_visit(t)!
		events += t.events.len
		replies += t.answers.len
		heard += t.heard.len
	}
	assert events == 106 && replies == 28 && heard == 45
	println('PASS all 12 Pi handshake cases, 13 sessions, 106 inputs, 28 replies and 45 ordered callbacks')
}

fn test_signal_and_hidden_pages_do_not_expose_a_prefix() ! {
	b := visit_binding()
	for signal in [false, true] {
		p := if signal { new_signal_page(b)! } else { new_page(b)! }
		if _ := p.restore() {
			assert false
		}
		p.arrive('dark')!
		if _ := p.set_appearance('bright') {
			assert false
		}
		hello := framed('{"version":1,"kind":"hello","sequence":3,"capabilities":["route"],"values":' + initial_values + '}')
		assert p.receive(b.origin, true, hello)!.answered
		p.frame(true)!
		assert p.frame(false)!.contains('ready')
		if signal {
			if _, _ := p.link_base(b.principal, b.product, b.room, 0) {
				assert false
			}
		} else {
			_, generation := p.link_base(b.principal, b.product, b.room, 0)!
			assert generation > 0
		}
		p.hide()!
		if _, _ := p.link_base(b.principal, b.product, b.room, 0) {
			assert false
		}
		assert p.set_appearance('light')! == ''
		assert p.restore()!.contains('"appearance":"light"')
		if _, _ := p.link_base(b.principal, b.product, b.room, 0) {
			assert false
		}
		assert p.stop()!.contains('bye')
		assert p.stop()! == ''
	}
	println('PASS hidden and signal-only frames, preference validation, restore and idempotent stop')
}
