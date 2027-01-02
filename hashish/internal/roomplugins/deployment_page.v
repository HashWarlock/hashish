module roomplugins

// Give a signed-in owner's page only a reporting capability. It belongs
// to the exact publication that supplied the page's running scripts. No
// plaintext actor, grant or artifact choice comes from the report itself.
@[noinit]
pub struct DeploymentPage {
	state &DeploymentState
	seq   int
}

pub fn (h PluginDeployment) page_reporter(kind string, principal string) !DeploymentPage {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	access := ReportAccess{!s.closed, kind == 'person', s.principal == principal, s.owner()}
	if !access.allows(s.grant) || !s.faults.started || s.stage != 0 { return error(report_denied) }
	return DeploymentPage{s, s.journal.seq}
}

// A page can only report public load diagnostics for currently served
// scripts. A new publication requires a new authenticated handle.
pub fn (page DeploymentPage) failed(text string) !int {
	mut s := page.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current() or { return error(report_denied) }
	if page.seq != s.journal.seq || s.stage != 0 { return error(report_denied) }
	mut served := map[string]bool{}
	for key in s.web.running.keys() { served[key] = true }
	items := deployment_reply(text, served) or { return error(report_denied) }
	access := ReportAccess{!s.closed, true, true, s.owner()}
	news := s.faults.page_failed(items, s.grant, access)!
	if news.len > 0 { s.advance()! }
	if !s.granted() { return error(report_denied) }
	return news.len
}
