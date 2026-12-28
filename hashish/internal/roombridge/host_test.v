module roombridge

import hashish.internal.chord
import json2
import os
import time

struct MessageCase {
	name   string
	page   bool
	wire   string
	expect string
}

struct RouteCase {
	key string
	own bool
}

struct Send {
	kind     string
	sequence i64
}

struct HandshakeStep {
	event      string
	wire       string
	covered    bool
	signed_out bool
	sends      []Send
}

struct Trace {
	name  string
	steps []HandshakeStep
}

struct WindowStep {
	event   WindowEvent
	effects []Effect
	view    View
}

struct Scenario {
	name  string
	route string
	steps []WindowStep
}

struct Cases {
	revision string
	messages []MessageCase
	routes   []RouteCase
	traces   []Trace
	windows  []Scenario
}

fn reference() !Cases {
	raw := $embed_file('@VMODROOT/hashish/internal/roombridge/testdata/bridge.json').to_string()
	data := json2.decode[Cases](raw, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return data
}

fn test_every_host_and_page_message_and_route_key() ! {
	c := reference()!
	assert c.messages.len == 88 && c.routes.len == 19
	mut failures := 0
	for m in c.messages {
		v := decode(m.wire) or { return error(m.name + ' ' + err.msg()) }
		actual := read(v, m.page).status
		if actual != m.expect {
			eprintln('MISMATCH ' + m.name + ' got ' + actual + ' expected ' + m.expect)
			failures++
		}
	}
	assert failures == 0
	for r in c.routes {
		assert route_key(r.key) == r.own, r.key
	}
}

fn test_handshakes_agree_on_every_reply_and_cover() ! {
	c := reference()!
	mut count := 0
	for t in c.traces {
		mut h := Handshake{}
		for i, s in t.steps {
			id := '${t.name} step ${i + 1}'
			r := read(chord.read_link_json(s.wire.bytes())!, true)
			sent := h.take(s.event, r)
			assert h.covered == s.covered, id
			assert h.signed_out == s.signed_out, id
			assert s.sends.len == int(sent != ''), id
			if sent != '' {
				assert s.sends[0] == Send{sent, h.sequence}, id
			}
			count++
		}
	}
	assert c.traces.len == 21 && count == 84
}

fn replay(windows []Scenario) !int {
	mut count := 0
	for t in windows {
		mut w := Window{}
		w.learn(t.route)
		for i, s in t.steps {
			actual := w.take(s.event)
			if actual != s.effects || w.view() != s.view {
				return error('${t.name} ${i + 1} ${s.event.kind}: ${actual} ${w.view()} expected ${s.effects} ${s.view}')
			}
			count++
		}
	}
	return count
}

fn test_recovery_at_each_desktop_window_step() ! {
	c := reference()!
	assert c.windows.len == 47 && replay(c.windows)! == 522
	if os.getenv('HASHISH_BRIDGE_BENCH') == '1' {
		println('trial,window_ns,steps')
		for trial in -9 .. 101 {
			t := time.new_stopwatch()
			count := replay(c.windows)!
			println('${trial},${t.elapsed().nanoseconds()},${count}')
		}
	}
}

struct Access {
mut:
	allowed bool = true
}

fn binding(mut a Access) Binding {
	return Binding{
		principal: 'sha256:' + '1'.repeat(64)
		product:   'billing'
		room:      '3b385249-9a25-411b-bd4d-2bfa341756bc'
		origin:    'https://fixture.invalid'
		authorize: fn [mut a] (u string, p string, r string, o string) i64 {
			if a.allowed && p == 'billing' && r == '3b385249-9a25-411b-bd4d-2bfa341756bc'
				&& u == 'sha256:' + '1'.repeat(64) && o == 'https://fixture.invalid' {
				return time.now().unix_milli() + 60000
			}
			return 0
		}
	}
}

fn loaded(h Host) ! {
	h.observe(WindowEvent{ kind: 'connected' })!
	h.observe(WindowEvent{ kind: 'committed', document: true, settled: true })!
	h.observe(WindowEvent{ kind: 'navigationEnded', settled: true })!
	b := h.observe(WindowEvent{ kind: 'checked', result: 'valid', measured: true })!
	assert b.effects[0].route == '/billing' && b.covered
}

fn test_two_peers_origin_paint_route_signout_and_revocation() ! {
	mut a := &Access{}
	b := binding(mut a)
	h := new_host(b, '/billing')!
	p := new_page(b)!
	loaded(h)!
	greet := p.arrive('system')!
	assert h.receive('https://other.invalid', true, greet)!.frames.len == 0
	assert h.receive(b.origin, false, greet)!.status == 'ignore'
	assert h.receive(b.origin, true, greet.replace('"version":1', '"version":1,"version":1'))!.status == 'report'
	if _ := h.observe(WindowEvent{ kind: 'ready' }) {
		assert false
	}
	hello := h.receive(b.origin, true, greet)!.frames.first()
	assert p.receive(b.origin, true, hello)!.metrics.len > 0
	assert p.frame(true)! == ''
	sizing := h.metrics(initial_values)!
	assert p.receive(b.origin, true, sizing.frames.first())!.status == 'take'
	assert p.frame(true)! == ''
	stale := p.frame(true)!
	newer := h.observe(WindowEvent{ kind: 'committed', document: true, settled: true })!
	assert h.receive(b.origin, true, stale)!.covered
	p.receive(b.origin, true, newer.frames.first())!
	assert p.frame(true)! == ''
	ready := p.frame(true)!
	assert !h.receive(b.origin, true, ready)!.covered
	assert p.frame(true)! == ''
	assert p.receive(b.origin, true, h.navigate('/review', 'push')!)!.route == '/review'
	assert h.receive(b.origin, true, p.route('/review', 'Review', 'push')!)!.route == '/review'
	for key in ['/_pi-roam/login', '/_p4/private', '/%5fpi-roam/private', '/%2Fhost', '/%ff',
		'/../secret'] {
		if _ := h.navigate(key, 'push') {
			assert false
		}
	}
	assert h.receive(b.origin, true, p.leave(true)!)!.view.state == 'signedOut'
	assert h.receive(b.origin, true, ready)!.covered
	if _ := h.navigate('/review', 'push') {
		assert false
	}
	a.allowed = false
	if _ := h.receive(b.origin, true, greet) {
		assert false
	}
	a.allowed = true
	if _ := h.receive(b.origin, true, greet) {
		assert false
	}
	h.close()
	p.close()
}

fn test_replaced_document_and_foreign_page_keep_independent_handshakes() ! {
	mut a := &Access{}
	b := binding(mut a)
	h := new_host(b, '/billing')!
	loaded(h)!
	h.observe(WindowEvent{ kind: 'committed', document: true, settled: true })!
	ready := framed('{"version":1,"kind":"ready","sequence":1}')
	assert !h.receive(b.origin, true, ready)!.covered
	h.observe(WindowEvent{ kind: 'navigationStarted' })!
	assert h.receive(b.origin, true, framed('{"version":1,"kind":"signedOut","sequence":1}'))!.covered
	batch := h.observe(WindowEvent{ kind: 'committed', document: true, settled: true })!
	assert batch.frames.len == 1 && batch.covered
	assert h.receive(b.origin, true, ready)!.covered
	assert !h.receive(b.origin, true, ready.replace(':1}', ':2}'))!.covered
	assert h.receive(b.origin, true, framed('{"version":2,"kind":"hello"}'))!.covered
	assert h.observe(WindowEvent{ kind: 'showAnyway' })!.covered
	for base in ['https://other.invalid', 'https://fixture.invalid.evil/',
		'https://fixture.invalid/?q=1'] {
		if _ := h.metrics(initial_values.replace('"regions":[]', '"regions":[],"linkBase":"' + base + '"')) {
			assert false
		}
	}
	if _ := h.metrics(initial_values.replace('"regions":[]', '"regions":[{"id":"a","x":0,"y":1,"width":3,"height":4},{"id":"a","x":0,"y":1,"width":3,"height":4}]')) {
		assert false
	}
	assert display_titles(r'{"key":"\ud800","title":"\ud800\ud800\udc00\\ud800"}') == r'{"key":"\ud800","title":"\ufffd\ud800\udc00\\ud800"}'
	h.close()
}
