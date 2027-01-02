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

fn test_browser_pages_isolate_handles_and_errors_and_reject_reuse() ! {
	mut m := &BrowserMock{}
	pages := browser_pages(fn [mut m] (q BrowserRequest) !BrowserReply {
		return m.respond(q)!
	})
	defer { pages.finish() or {} }
	a := pages.start(Viewport{})!
	b := pages.start(Viewport{width:390, height:844, phone:true})!
	assert a == 1 && b == 2 && m.seen[0].page != m.seen[1].page
	first := pages.page(a)!
	second := pages.page(b)!
	m.events = [BrowserEvent{'error','first only'}]
	first.browser.open('/')!
	m.events = []
	second.browser.open('/')!
	assert first.errors.errors() == ['first only'] && second.errors.errors().len == 0
	assert m.seen[2].page == m.seen[0].page && m.seen[3].page == m.seen[1].page
	assert m.seen[2].sequence == 2 && m.seen[3].sequence == 2
	pages.close(a)!
	m.mode = 'start'
	if _ := pages.start(Viewport{}) { assert false }
	m.mode = ''
	assert pages.start(Viewport{})! == 4
	for stale in [min_int, 0, a, 3, 5, max_int] {
		if _ := pages.page(stale) { assert false }
	}
	seen := m.seen.len
	if _ := first.browser.text('#stale') { assert false }
	assert m.seen.len == seen
	assert second.browser.text('#still_open')! == 'ok'
	pages.finish()!
	assert pages.state.open.len == 0
	if _ := pages.start(Viewport{}) { assert false }
	if _ := second.browser.text('#stale') { assert false }
}

fn test_browser_pages_retry_disposal_and_respect_lifetime_limits() ! {
	mut m := &BrowserMock{}
	pages := browser_pages(fn [mut m] (q BrowserRequest) !BrowserReply {
		return m.respond(q)!
	})
	for _ in 0 .. 32 { pages.start(Viewport{})! }
	if _ := pages.start(Viewport{}) { assert false }
	assert m.seen.len == 32
	m.mode = 'close'
	pages.close(1) or {
		if _ := pages.page(1) { assert false }
		assert pages.page(2)!.browser.viewport().width == 1280
	}
	pages.finish() or {
		assert pages.state.open.len == 32 && m.seen.len == 65
		m.mode = ''
		pages.finish()!
		pages.finish()!
		assert pages.state.open.len == 0 && m.seen.len == 97
		next := browser_pages(fn [mut m] (q BrowserRequest) !BrowserReply {
			return m.respond(q)!
		})
		mut book := next.state
		book.issued = 4095
		assert next.start(Viewport{})! == 4096
		next.close(4096)!
		if _ := next.start(Viewport{}) { assert false }
		return
	}
	assert false
}

fn test_browser_pages_copies_end_together_during_a_read() ! {
	mut m := &BrowserMock{}
	pages := browser_pages(fn [mut m] (q BrowserRequest) !BrowserReply {
		return m.respond(q)!
	})
	other := pages
	a := pages.start(Viewport{})!
	assert other.start(Viewport{})! == a + 1
	page := other.page(a)!.browser
	m.during = fn [other] () {
		other.finish() or {
			// One page still has an outstanding driver acknowledgement.
			assert other.state.open.len == 1
			return
		}
		assert false
	}
	if _ := page.text('#read') { assert false }
	if _ := pages.start(Viewport{}) { assert false }
	if _ := other.page(a) { assert false }
	assert m.seen.filter(it.action == 'close').len == 2
	pages.finish()!
	assert other.state.open.len == 0
	assert m.seen.filter(it.action == 'close').len == 2
}
