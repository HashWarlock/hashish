module testing

import json2

struct PageInput {
	width  int
	height int
	phone  bool
	dark   bool
	inputs []string
}

struct EventHistory {
	allow    bool
	events   []BrowserEvent
	errors   []string
	warnings []string
}

struct BrowserReference {
	revision string
	views    []PageInput
	traces   []EventHistory
}

struct BrowserMock {
mut:
	seen   []BrowserRequest
	mode   string
	events []BrowserEvent
	during fn () = fn () {}
}

fn (mut m BrowserMock) respond(q BrowserRequest) !BrowserReply {
	m.seen << q
	if q.action == 'text' { m.during() }
	if m.mode == q.action { return error('private adapter detail') }
	if m.mode == 'stale' {
		return BrowserReply{q.page, q.sequence - 1, true, 'unexpected', m.events}
	}
	if m.mode == 'wrong' { return BrowserReply{'other', q.sequence, true, 'unexpected', m.events} }
	if m.mode == 'large' { return BrowserReply{q.page, q.sequence, true, 'x'.repeat(16385), []} }
	return BrowserReply{q.page, q.sequence, true, 'ok', m.events}
}

fn (mut m BrowserMock) start(c CaseWaits, errors PageErrors, view Viewport) !Browser {
	return start_browser(c, errors, view, fn [mut m] (q BrowserRequest) !BrowserReply {
		return m.respond(q)!
	})!
}

fn test_pinned_event_projection_and_browser_inputs() ! {
	data := $embed_file('@VMODROOT/hashish/testing/testdata/pi-browser-sessions.json').to_string()
	ref := json2.decode[BrowserReference](data, strict: true)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.traces.len == 12 && ref.views.len == 2
	for i, row in ref.traces {
		c := new_case_waits('browser')
		events := new_page_errors(true, if row.allow { 'fixture' } else { '' })
		mut m := &BrowserMock{}
		view := if i % 2 == 0 { Viewport{} } else { Viewport{390, 844, true, true} }
		b := m.start(c, events, view)!
		input := ref.views[i % 2]
		assert m.seen[0].viewport == Viewport{input.width, input.height, input.phone, input.dark}
		b.type_text('#input', 'hello')!
		b.key('enter')!
		b.key('escape')!
		assert [m.seen[1].target, m.seen[1].value, m.seen[2].action.capitalize(),
			m.seen[3].action.capitalize()] == input.inputs
		m.events = row.events.clone()
		b.ready('#view')!
		assert events.errors() == row.errors
		assert events.warnings() == row.warnings
		b.close()!
		c.end(false)
	}
}

fn test_browser_scope_and_stale_replies() ! {
	c := new_case_waits('scope')
	defer { c.end(false) }
	events := new_page_errors(true, '')
	mut m := &BrowserMock{}
	if _ := m.start(c, events, Viewport{0, 0, false, false}) {
		assert false
	}
	assert m.seen.len == 0
	b := m.start(c, events, Viewport{})!
	for route in ['//other', 'file:///users', 'https://other', '/../a', '/a/./b', '/token?auth=abc',
		'/a#b', '/private%2Ffile', '/a\\b'] {
		if _ := b.open(route) {
			assert false
		}
	}
	if _ := b.type_text('#input', 'x'.repeat(4097)) {
		assert false
	}
	if _ := b.click('javascript:unsafe') {
		assert false
	}
	assert m.seen.len == 1
	m.events = [BrowserEvent{'error', 'private adapter detail'}]
	for mode in ['wrong', 'stale', 'large', 'text'] {
		m.mode = mode
		mut failed := false
		b.text('#safe') or {
			assert err.msg() == page_unavailable
			failed = true
			''
		}
		assert failed && events.errors().len == 0
	}
	m.mode = 'close'
	if _ := b.close() {
		assert false
	}
	m.mode = ''
	b.close()!
	b.close()!
	assert m.seen.filter(it.action == 'close').len == 2
	if _ := b.open('/w/pi') {
		assert false
	}
}

fn test_browser_interruptions() ! {
	for mode in ['start', 'dispose', 'end'] {
		c := new_case_waits('same-name')
		events := new_page_errors(false, '')
		mut m := &BrowserMock{ mode: mode }
		if mode == 'start' {
			if _ := m.start(c, events, Viewport{}) {
				assert false
			}
		} else {
			b := m.start(c, events, Viewport{})!
			m.during = fn [b, c, mode] () {
				if mode == 'dispose' {
					b.close() or { panic(err) }
				} else {
					c.end(true)
				}
			}
			if _ := b.text('#safe') {
				assert false
			}
			b.close()!
		}
		assert m.seen.filter(it.action == 'close').len == 1
		c.end(false)
	}
}
