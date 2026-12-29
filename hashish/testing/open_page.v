module testing

import hashish.internal.contracts

// The browser adapter gets a scoped client instead of a sign-in token.
// Each page owns its connection even for two pages of the same person.
pub type PageDriver = fn (LocalClient, BrowserRequest) !BrowserReply

pub struct PageOptions {
pub:
	person                string
	resolve               ?fn (Host) !string
	viewport              Viewport
	allow_warnings_reason string
}

@[noinit]
pub struct OpenedPage {
	owned bool
pub:
	server  Host
	browser Browser
	client  LocalClient
	person  Actor
	origin  string
}

// Browser actions are serialized by Browser. If startup throws there
// is no handle to close. The host still retires the sign-in and tree.
@[heap]
struct PageBridge {
	cases  CaseWaits
	client LocalClient
	person Actor
	driver PageDriver @[required]
mut:
	started bool
	ended   bool
}

fn (mut bridge PageBridge) act(request BrowserRequest) !BrowserReply {
	client := bridge.client
	if request.action == 'close' {
		// Browser already suppresses repeats after success. A second
		// dispatch means the driver failed its first close. Preserve
		// that failure so shutdown cannot approve a tree handoff.
		if bridge.ended { return error(page_unavailable) }
		if !bridge.started {
			return BrowserReply{ page: request.page, sequence: request.sequence, ok: true }
		}
		bridge.ended = true
		return bridge.driver(client, request)!
	}
	mut instance := client.state.host.instance
	instance.enter()!
	defer { instance.work.done() }
	if !bridge.current() { return error(page_unavailable) }
	reply := bridge.driver(client, request)!
	bridge.started = true
	if !bridge.current() || reply.text.len > 16384 || reply.events.len > 4160 {
		return error(page_unavailable)
	}
	instance.gate.lock()
	tokens := instance.issued.keys()
	instance.gate.unlock()
	if !public_text(reply.text, tokens) { return error(page_unavailable) }
	for event in reply.events {
		if event.text.len > 1024 || !public_text(event.text, tokens) {
			return error(page_unavailable)
		}
	}
	if !bridge.current() { return error(page_unavailable) }
	return reply
}

fn (bridge PageBridge) current() bool {
	server := bridge.client.state.host
	actor := server.authenticate('Bearer ' + bridge.client.state.token) or { return false }
	return contracts.fixture_page_access(bridge.cases.active(), server.instance.live(),
		actor.id == bridge.person.id, actor.kind == 'person', actor.sign_in != '' && actor.sign_in == bridge.person.sign_in)
}

pub fn (site Loopback) link_page(cases CaseWaits, options PageOptions, driver PageDriver) !OpenedPage {
	host := site.host
	cases.use_server(host)!
	choice := contracts.fixture_page_identity(cases.active(), options.person != '', options.resolve != none)
	mut name := options.person
	if choice == 2 {
		resolve := options.resolve or { return error(page_unavailable) }
		name = resolve(host) or { return error(page_unavailable) }
	}
	if choice == 0 || !label(name) || !cases.active() { return error(page_unavailable) }
	client := site.client('person', name) or { return error(page_unavailable) }
	mut linked := false
	defer { if !linked { client.close() } }
	person := client.principal()!
	if person.kind != 'person' || person.id != name || person.sign_in == '' {
		return error(page_unavailable)
	}
	mut bridge := &PageBridge{ cases: cases, client: client, person: person, driver: driver }
	errors := PageErrors{
		state: &PageState{
			allowed: options.allow_warnings_reason.trim_space() != ''
			log:     fn [host] (message string) {
				host.report(ServerIssue{'page_error', message}) or {}
			}
		}
	}
	browser := start_browser(cases, errors, options.viewport, fn [mut bridge] (request BrowserRequest) !BrowserReply {
		return bridge.act(request)!
	})!
	mut state := browser.state
	state.render_access = fn [bridge] () bool { return bridge.current() }
	host.on_close(fn [browser] () ! { browser.close()! }) or {
		browser.close() or {}
		return error(page_unavailable)
	}
	if !bridge.current() {
		browser.close() or {}
		return error(page_unavailable)
	}
	linked = true
	return OpenedPage{false, host, browser, client, person, 'http://' + site.address}
}

// Create an isolated server with the page. A page linked explicitly via
// site.link_page instead leaves its shared server with its original owner.
pub fn open_page(cases CaseWaits, options Options, listener ListenerOptions, page PageOptions, driver PageDriver) !OpenedPage {
	host := test_server(options)!
	mut success := false
	defer { if !success { host.close() or {} } }
	site := host.loopback(listener)!
	started := site.link_page(cases, page, driver)!
	success = true
	return OpenedPage{ ...started, owned: true }
}

pub fn (p OpenedPage) open(path string) ! {
	p.browser.open(path)!
}

pub fn (p OpenedPage) close() ! {
	mut ok := true
	p.browser.close() or { ok = false }
	p.client.close()
	if p.owned {
		p.server.close() or { ok = false }
	}
	if !ok { return error(page_unavailable) }
}
