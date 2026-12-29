module testing

import hashish.internal.contracts
import sync

// Fixture labels only. External adapters must translate private error
// objects to a public description before reporting them.
pub struct ServerIssue {
pub:
	kind    string
	message string
}

pub struct ServerReport {
pub:
	errors      []ServerIssue
	waiting     []string
	page_errors []string
	dropped     int
}

// A case may retain this journal after a restart. It holds no host,
// directory, browser, callable or credentials.
@[heap]
struct ServerJournal {
	gate &sync.Mutex = sync.new_mutex()
mut:
	errors      []ServerIssue
	waiting     []string
	page_errors []string
	dropped     int
}

fn (mut journal ServerJournal) record(server bool, active bool, issue ServerIssue) bool {
	text := page_line(issue.message)
	valid := issue.kind in ['host', 'http', 'plugins', 'plugin_failed', 'web_plugin_failed', 'base',
		'apply_record', 'sources', 'apply_waiting', 'page_error']
		&& text.trim_space() != '' && !text.to_lower().contains('bearer ') && !text.bytes().any(it < 32 || it == 127)
	journal.gate.lock()
	defer { journal.gate.unlock() }
	total := journal.errors.len + journal.waiting.len + journal.page_errors.len
	match contracts.fixture_report(server, active, valid, issue.kind, total) {
		1 { journal.errors << ServerIssue{issue.kind, text} }
		2 { journal.waiting << text }
		3 { journal.page_errors << text }
		4 { journal.dropped++ }
		else { return false }
	}
	return true
}

fn (journal &ServerJournal) snapshot() ServerReport {
	journal.gate.lock()
	defer { journal.gate.unlock() }
	return ServerReport{journal.errors.clone(), journal.waiting.clone(), journal.page_errors.clone(), journal.dropped}
}

// Never copy an issued token into a case report, even if a driver
// accidentally returns another page's bare token without its header.
fn public_text(value string, tokens []string) bool {
	if value.to_lower().contains('bearer ') { return false }
	if value.len < 64 { return true }
	for token in tokens {
		if value.contains(token) { return false }
	}
	return true
}

pub fn (h Host) report(issue ServerIssue) ! {
	mut s := h.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	if issue.message.len > 4096 || !public_text(issue.message, s.issued.keys())
		|| !s.journal.record(s.plan.tier == 3, s.active, issue) {
		return error(unavailable)
	}
}

pub fn (h Host) diagnostics() ServerReport {
	return h.instance.journal.snapshot()
}

// Teardown runs after sign-ins have been retired. Store only a fixed
// description, never the exception returned by a plugin or driver.
fn (mut s Instance) cleanup_failed(text string) {
	s.failed = true
	s.journal.record(s.plan.tier == 3, true, ServerIssue{'host', text})
}

pub struct PageReport {
pub:
	errors   []string
	warnings []string
}

pub struct CaseDiagnostics {
pub:
	servers []ServerReport
	pages   []PageReport
}

pub fn (d CaseDiagnostics) clean() bool {
	// Server page logs describe the page errors already counted at
	// their origin. Apply-in-progress notes are informational.
	for server in d.servers {
		if !contracts.fixture_report_clean(server.errors.len, 0, server.dropped) { return false }
	}
	for page in d.pages {
		if !contracts.fixture_report_clean(0, page.errors.len, 0) { return false }
	}
	return true
}

fn case_diagnostics(journals []&ServerJournal, pages []PageErrors) CaseDiagnostics {
	mut hosts := []ServerReport{}
	for journal in journals {
		hosts << journal.snapshot()
	}
	mut observations := []PageReport{}
	for page in pages {
		mut state := page.state
		state.gate.lock()
		observations << PageReport{state.lines.clone(), state.warnings.clone()}
		state.gate.unlock()
	}
	return CaseDiagnostics{hosts, observations}
}

pub fn (c CaseWaits) use_server(h Host) ! {
	mut book := c.book
	book.gate.lock()
	defer { book.gate.unlock() }
	if book.ended || h.instance.plan.tier != 3 || !h.instance.live() { return error(unavailable) }
	for journal in book.servers {
		if journal == h.instance.journal { return }
	}
	if contracts.wait_note(true, false, book.servers.len, true) != 1 { return error(unavailable) }
	book.servers << h.instance.journal
}

pub fn (c CaseWaits) diagnostics() CaseDiagnostics {
	mut book := c.book
	book.gate.lock()
	journals := book.servers.clone()
	pages := book.pages.clone()
	book.gate.unlock()
	return case_diagnostics(journals, pages)
}
