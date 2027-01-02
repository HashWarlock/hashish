module testing

// The browser adapter supplies display text, raw frames and a page-local
// identity for a caught object. Only an explicit connection transmits data.
import hashish.internal.model { encode }
import hashish.internal.roomplugins
import sync
import time

pub type PageFault = roomplugins.PageFault

@[heap]
struct BrowserDiagnostics {
	gate &sync.Mutex = sync.new_mutex()
	wake chan bool   = chan bool{cap: 1}
	done chan bool   = chan bool{cap: 1}
mut:
	book    roomplugins.PageCollector
	running bool
	closed  bool
	failed  bool
}

fn (b Browser) page_diagnostics(create bool) !&BrowserDiagnostics {
	mut p := b.state
	p.lock.lock()
	defer { p.lock.unlock() }
	if p.closed || !p.cases.active() { return error(page_unavailable) }
	if current := p.diagnostics { return current }
	if !create { return error(page_unavailable) }
	collector := &BrowserDiagnostics{ book: roomplugins.new_collector(p.id)! }
	p.diagnostics = collector
	return collector
}

fn (d &BrowserDiagnostics) signal() {
	select {
		d.wake <- true {
		}
		else {
		}
	}
}

fn (mut state BrowserDiagnostics) stop() {
	state.gate.lock()
	wait := !state.closed && state.running
	state.closed = true
	state.book = roomplugins.PageCollector{}
	state.gate.unlock()
	if wait {
		state.signal()
		_ := <-state.done
	}
}

fn (mut state BrowserDiagnostics) add(fault PageFault) ! {
	state.gate.lock()
	defer { state.gate.unlock() }
	if state.closed || state.failed { return error(page_unavailable) }
	state.book.capture(roomplugins.PageFault(fault), time.now().unix_milli())!
	if state.running { state.signal() }
}

// Start buffering validated exception events before a person connects.
// The default browser records only its existing local diagnostics.
pub fn (b Browser) collect_page_errors() ! {
	b.page_diagnostics(true)!
}

pub fn (b Browser) capture_page_error(fault PageFault) ! {
	mut d := b.page_diagnostics(true)!
	d.add(fault)!
}

// A validated exception event can include a multiline V8 or WebKit stack.
// Console errors, warnings and render counters are separate diagnostics.
fn (b Browser) collect_exception(text string) {
	mut d := b.page_diagnostics(false) or { return }
	d.add(PageFault{ kind: 'uncaught', message: text.all_before('\n'), stack: text }) or {}
}

pub fn (b Browser) scripts_changed() ! {
	mut d := b.page_diagnostics(true)!
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.closed || d.failed { return error(page_unavailable) }
	d.book.scripts_changed()
}

pub fn (b Browser) connect_page_errors(client LocalClient) ! {
	mut d := b.page_diagnostics(true)!
	reporter := client.page_error_reporter()!
	mut started := false
	defer { if !started { reporter.release() or {} } }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.closed || d.running || d.failed { return error(page_unavailable) }
	mut session := client.state
	session.gate.lock()
	if session.closed {
		session.gate.unlock()
		return error(page_unavailable)
	}
	session.report_wakes[reporter.id] = d.wake
	session.gate.unlock()
	d.book.connect(time.now().unix_milli())
	d.running = true
	started = true
	spawn b.report_loop(mut d, reporter)
}

fn (b Browser) reporting_live() bool {
	p := b.state
	p.lock.lock()
	defer { p.lock.unlock() }
	return !p.closed && p.cases.active()
}

// A single loop coalesces timer changes and releases its write-only
// handle on close. No socket operation runs under a page or collector
// lock. A failed transmission is never retried under another sign-in.
fn (b Browser) report_loop(mut d BrowserDiagnostics, reporter ClientObject) {
	mut session := reporter.client.state
	defer {
		session.gate.lock()
		session.report_wakes.delete(reporter.id)
		session.gate.unlock()
		reporter.release() or {}
		d.gate.lock()
		d.book = roomplugins.PageCollector{}
		d.failed = !d.closed
		d.running = false
		d.gate.unlock()
		d.done <- true
	}
	for b.reporting_live() {
		session.gate.lock()
		ended := session.closed
		session.gate.unlock()
		if ended { return }
		d.gate.lock()
		if d.closed {
			d.gate.unlock()
			return
		}
		now := time.now().unix_milli()
		payload := d.book.flush(now)
		due := d.book.deadline()
		d.gate.unlock()
		if batch := payload {
			s := reporter.client.state.host.instance
			s.gate.lock()
			keys := s.issued.keys()
			s.gate.unlock()
			if !b.reporting_live() { return }
			if !public_text(encode(batch), keys) { continue }
			reporter.call(0, batch) or { return }
			continue
		}
		if due == 0 {
			_ := <-d.wake
		} else if due > now {
			wait := if due - now > 10000 { i64(10000) } else { due - now }
			select {
				_ := <-d.wake {
				}
				wait * time.millisecond {
				}
			}
		}
	}
}
