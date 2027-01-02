module testing

import hashish.internal.contracts

// A serial driver can hold several independent live pages. The host owns
// one run per input stream. Handles are local to that stream.
@[noinit]
pub struct BrowserPages {
	state &BrowserPageRun
}

@[heap]
struct BrowserPageRun {
	driver BrowserDriver @[required]
	permit chan bool = chan bool{cap: 1}
mut:
	issued int
	ended  bool
	open   map[int]BrowserPage
}

@[noinit]
pub struct BrowserPage {
	cases CaseWaits
pub:
	browser Browser
	errors  PageErrors
}

pub fn browser_pages(driver BrowserDriver) BrowserPages {
	run := &BrowserPageRun{driver: driver}
	run.permit <- true
	return BrowserPages{run}
}

// All copies share the same lifetime. Reject driver callbacks that
// re-enter a start or cleanup instead of blocking on their own request.
fn (pages BrowserPages) enter() !&BrowserPageRun {
	select {
		_ := <-pages.state.permit {}
		else { return error(page_unavailable) }
	}
	return pages.state
}

pub fn (pages BrowserPages) start(view Viewport) !int {
	mut run := pages.enter()!
	defer { run.permit <- true }
	handle := contracts.browser_page_number(run.ended, run.issued, run.open.len)
	if handle == 0 { return error(page_unavailable) }
	run.issued = handle
	cases := new_case_waits('browser page ' + handle.str())
	log := new_page_errors(true, '')
	browser := start_browser(cases, log, view, run.driver) or {
		cases.end(true)
		return error(page_unavailable)
	}
	run.open[handle] = BrowserPage{cases, browser, log}
	return handle
}

pub fn (pages BrowserPages) page(handle int) !BrowserPage {
	run := pages.enter()!
	defer { run.permit <- true }
	if !contracts.browser_page_live(run.ended, run.issued, handle, handle in run.open) {
		return error(page_unavailable)
	}
	p := run.open[handle] or { return error(page_unavailable) }
	if !p.cases.active() { return error(page_unavailable) }
	return p
}

// A failed close leaves a retired browser for cleanup retry. A copy of
// its Browser can no longer send input or consume another page's reply.
fn (mut run BrowserPageRun) release(handle int) ! {
	p := run.open[handle] or { return error(page_unavailable) }
	p.cases.end(false)
	p.browser.close()!
	// An in-flight action defers disposal until it returns. Retain the
	// entry until the adapter acknowledges cleanup.
	mut state := p.browser.state
	state.lock.lock()
	done := state.disposed
	state.lock.unlock()
	if !done { return error(page_unavailable) }
	run.open.delete(handle)
}

pub fn (pages BrowserPages) close(handle int) ! {
	mut run := pages.enter()!
	defer { run.permit <- true }
	run.release(handle)!
}

pub fn (pages BrowserPages) finish() ! {
	mut run := pages.enter()!
	defer { run.permit <- true }
	run.ended = true
	mut failed := false
	for handle in run.open.keys() {
		run.release(handle) or { failed = true }
	}
	if failed { return error(page_unavailable) }
}
