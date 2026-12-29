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
	id       string
	cases    CaseWaits
	errors   PageErrors
	viewport Viewport
	driver   BrowserDriver @[required]
mut:
	lock      &sync.Mutex = sync.new_mutex()
	number    int
	busy      bool
	closed    bool
	disposing bool
	disposed  bool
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
	if action in ['text', 'click', 'type', 'ready'] {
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

fn (b Browser) call(action string, target string, value string) !string {
	mut p := b.state
	valid := browser_input(action, target, value)
	known := action in ['open', 'text', 'click', 'type', 'ready', 'back', 'forward', 'reload',
		'enter', 'escape', 'screenshot']
	p.lock.lock()
	if !contracts.browser_send(p.cases.active(), p.closed, p.busy, known || (action == 'start' && p.number == 0), valid, p.number) {
		p.lock.unlock()
		return error(page_unavailable)
	}
	p.number++
	request := BrowserRequest{p.id, p.number, p.viewport, action, target, value}
	p.busy = true
	p.lock.unlock()
	defer {
		p.lock.lock()
		p.busy = false
		p.lock.unlock()
		b.dispose() or {}
	}
	wait := p.cases.page_wait(fn [action] () string { return 'Browser ' + action })!
	defer { wait.settle() }
	reply := p.driver(request) or { return error(page_unavailable) }
	p.lock.lock()
	closed := p.closed
	p.lock.unlock()
	same := reply.page == request.page && reply.sequence == request.sequence
	if !contracts.browser_return(p.cases.active() && !wait.aborted(), closed, same, reply.ok, reply.text.len, reply.events.len)
		|| !utf8.validate_str(reply.text) || reply.events.any(it.text.len > 1024 || it.kind !in [
		'error',
		'exception',
		'warning',
	]) {
		return error(page_unavailable)
	}
	for event in reply.events {
		match event.kind {
			'warning' { p.errors.warn(event.text) }
			'exception' { p.errors.report('uncaught: ' + event.text, false) }
			else { p.errors.report(event.text, false) }
		}
	}
	return reply.text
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
	b.call(step, '', '')!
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
	p.lock.unlock()
	reply := p.driver(request) or { BrowserReply{} }
	ok := reply.ok && reply.page == request.page && reply.sequence == request.sequence
	p.lock.lock()
	p.disposed = ok
	p.disposing = false
	p.lock.unlock()
	if !ok { return error(page_unavailable) }
}
