module testing

// The native case owns session identity, lifecycle and assertions. The
// adapter owns browser contexts, sign-in and the allowed loopback origin.
// Use only synthetic input and public fixture diagnostics.
import encoding.utf8
import hashish.internal.contracts
import rand
import sync

pub struct Viewport {
pub:
	width  int = 1280
	height int = 900
	phone  bool
	dark   bool
}

pub struct BrowserRequest {
pub:
	page     string
	sequence int
	viewport Viewport
	action   string
	target   string
	value    string
}

pub struct BrowserEvent {
pub:
	kind string
	text string
}

pub struct BrowserReply {
pub:
	page     string
	sequence int
	ok       bool
	text     string
	events   []BrowserEvent
}

pub type BrowserDriver = fn (BrowserRequest) !BrowserReply

@[noinit]
pub struct Browser {
	state &BrowserState
}

@[heap]
struct BrowserState {
	id     string
	cases  CaseWaits
	errors PageErrors
	driver BrowserDriver @[required]
mut:
	viewport       Viewport
	allow_warnings bool
	console        []string
	renders        RenderQueue
	render_access  ?fn () bool
	diagnostics    ?&BrowserDiagnostics
	lock           &sync.Mutex = sync.new_mutex()
	number         int
	busy           bool
	closed         bool
	disposing      bool
	disposed       bool
}

const page_unavailable = 'Vroom test browser unavailable'

pub fn start_browser(cases CaseWaits, errors PageErrors, viewport Viewport, driver BrowserDriver) !Browser {
	key := rand.uuid_v4()
	if !contracts.browser_start(cases.active(), viewport.width, viewport.height, key != '') {
		return error(page_unavailable)
	}
	cases.use_page(errors)!
	page := Browser{&BrowserState{ id: key, cases: cases, errors: errors, viewport: viewport, driver: driver }}
	page.call('start', '', '') or {
		page.close() or {}
		return error(page_unavailable)
	}
	return page
}

fn safe_path(path string) bool {
	if path.len !in 1 .. 513 || !path.starts_with('/') || path.contains('//') { return false }
	for part in path.split('/') {
		if part in ['.', '..'] || !part.bytes().all(it.is_alnum() || it in [`_`, `-`, `.`]) {
			return false
		}
	}
	return true
}

fn browser_input(action string, target string, value string) bool {
	if action == 'open' { return safe_path(target) && value == '' }
	if action in ['text', 'click', 'type', 'ready', 'box', 'settled', 'element'] {
		if target.len !in 2 .. 129 || !target.starts_with('#')
			|| !target[1..].bytes().all(it.is_alnum() || it in [`_`, `-`]) {
			return false
		}
		if action == 'type' {
			return value.len <= 4096 && utf8.validate_str(value) && !value.contains_u8(0)
		}
		return value == ''
	}
	return target == '' && value == ''
}

// A gesture holds one slot for its entire stream. The driver runs outside
// the state lock and may close the page or cancel its case at any time.
struct BrowserTurn {
	page Browser
	wait CaseWait
	view Viewport
}

struct BrowserAnswer {
	text     string
	warnings []string
}

fn (b Browser) begin(action string, valid bool, cost int) !BrowserTurn {
	return b.begin_named(action, valid, cost, fn [action] () string { return 'Browser ' + action })
}

fn (b Browser) begin_named(action string, valid bool, cost int, where fn () string) !BrowserTurn {
	mut p := b.state
	p.lock.lock()
	known := action in ['open', 'text', 'click', 'type', 'ready', 'back', 'forward', 'reload',
		'enter', 'escape', 'screenshot', 'size', 'color_scheme', 'history', 'leave', 'settled',
		'box', 'wheel', 'drag', 'swipe', 'tap', 'hover', 'press_mouse', 'press', 'insert_text', 'element',
		'accessibility', 'probe', 'record_attribute', 'attribute_values', 'record_frames',
		'sent_frames'] || (action == 'start' && p.number == 0)
	if !contracts.browser_send(p.cases.active(), p.closed, p.busy, known, valid, p.number)
		|| !contracts.browser_reserve(p.number, cost) {
		p.lock.unlock()
		return error(page_unavailable)
	}
	p.busy = true
	view := p.viewport
	p.lock.unlock()
	wait := p.cases.page_wait(where) or {
		b.release(false, false)
		return error(page_unavailable)
	}
	return BrowserTurn{b, wait, view}
}

fn (b Browser) release(changed bool, completed bool) {
	mut p := b.state
	p.lock.lock()
	p.closed = contracts.browser_retire(p.closed, changed, completed)
	p.busy = false
	p.lock.unlock()
	b.dispose() or {}
}

fn (t BrowserTurn) end(changed bool, completed bool) {
	t.wait.settle()
	t.page.release(changed, completed)
}

fn (t BrowserTurn) exchange(action string, target string, value string, view Viewport) !BrowserAnswer {
	mut p := t.page.state
	p.lock.lock()
	if !contracts.browser_dispatch(p.cases.active(), p.closed, p.busy, t.wait.aborted(), p.number) {
		p.lock.unlock()
		return error(page_unavailable)
	}
	p.number++
	request := BrowserRequest{p.id, p.number, view, action, target, value}
	p.lock.unlock()
	reply := p.driver(request) or { return error(page_unavailable) }
	// Validate the entire batch before accepting a new viewport or any
	// diagnostics. A stale response cannot log into another session.
	same := reply.page == request.page && reply.sequence == request.sequence
	records := render_batch(reply.events)!
	diagnostics := reply.events.len - records.len
	p.lock.lock()
	if !contracts.browser_return(p.cases.active() && !t.wait.aborted(), p.closed, same, reply.ok,
		reply.text.len, diagnostics) || !utf8.validate_str(reply.text)
		|| !contracts.render_fit(p.renders.total, records.len, diagnostics) {
		p.lock.unlock()
		return error(page_unavailable)
	}
	p.renders.append(records)
	p.viewport = view
	allowed := p.allow_warnings
	for event in reply.events {
		if event.kind == 'render' { continue }
		if p.console.len == 256 { p.console.delete(0) }
		p.console << page_line(if event.kind == 'exception' {
			'uncaught: ' + event.text
		} else {
			event.text
		})
	}
	p.lock.unlock()
	mut warnings := []string{}
	for event in reply.events {
		match event.kind {
			'warning' {
				if p.errors.receive_warning(event.text, allowed) {
					warnings << page_line(event.text)
				}
			}
			'exception' {
				p.errors.report('uncaught: ' + event.text, false)
				t.page.collect_exception(event.text)
			}
			'error' { p.errors.report(event.text, false) }
			else {}
		}
	}
	return BrowserAnswer{reply.text, warnings}
}

fn (t BrowserTurn) send(action string, target string, value string) !string {
	answer := t.exchange(action, target, value, t.view)!
	return answer.text
}

fn (b Browser) call(action string, target string, value string) !string {
	t := b.begin(action, browser_input(action, target, value), 1)!
	defer { t.end(false, true) }
	return t.send(action, target, value)!
}

pub fn (b Browser) open(path string) ! {
	b.call('open', path, '')!
}

pub fn (b Browser) text(selector string) !string {
	return b.call('text', selector, '')!
}

pub fn (b Browser) click(selector string) ! {
	b.call('click', selector, '')!
}

pub fn (b Browser) type_text(selector string, value string) ! {
	b.call('type', selector, value)!
}

pub fn (b Browser) ready(selector string) ! {
	b.call('ready', selector, '')!
}

pub fn (b Browser) navigate(step string) ! {
	if step !in ['back', 'forward', 'reload'] { return error(page_unavailable) }
	if step == 'reload' {
		b.call(step, '', '')!
		return
	}
	// Keep the inspected history and the navigation in one turn. An
	// absent entry leaves this signed-in browser usable.
	t := b.begin(step, true, 2)!
	mut sent := false
	mut done := false
	defer { t.end(sent, done) }
	history := browser_history_result(t.send('history', '', '')!)!
	if !contracts.browser_step(history.index, history.paths.len, step == 'forward') {
		return error('no history entry')
	}
	sent = true
	t.send(step, '', '')!
	done = true
}

pub fn (b Browser) key(key string) ! {
	if key !in ['enter', 'escape'] { return error(page_unavailable) }
	b.call(key, '', '')!
}

// The adapter writes the screenshot inside its private fixture directory.
pub fn (b Browser) screenshot() ! {
	b.call('screenshot', '', '')!
}

pub fn (b Browser) close() ! {
	mut p := b.state
	p.lock.lock()
	p.closed = true
	p.renders = RenderQueue{}
	p.lock.unlock()
	b.dispose()!
}

fn (b Browser) dispose() ! {
	mut p := b.state
	p.lock.lock()
	if !contracts.browser_cleanup(p.closed, p.busy, p.disposed, p.disposing) {
		p.lock.unlock()
		return
	}
	p.disposing = true
	p.number++
	request := BrowserRequest{p.id, p.number, p.viewport, 'close', '', ''}
	diagnostics := p.diagnostics
	p.diagnostics = none
	p.lock.unlock()
	if mut reports := diagnostics { reports.stop() }
	reply := p.driver(request) or { BrowserReply{} }
	ok := reply.ok && reply.page == request.page && reply.sequence == request.sequence
	p.lock.lock()
	p.disposed = ok
	p.disposing = false
	p.lock.unlock()
	if !ok { return error(page_unavailable) }
}
