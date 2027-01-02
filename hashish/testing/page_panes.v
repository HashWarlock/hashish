module testing

// A test layout belongs to one mounted, authenticated page. The host
// supplies the grouping. Browser events cannot substitute another plan.
import hashish.internal.roomplugins

pub type WebPaneSlot = roomplugins.PaneSlot
pub type WebPaneGroup = roomplugins.PaneGroup
pub type WebPanePlan = roomplugins.PanePlan
pub type WebPaneView = roomplugins.PaneView
pub type WebPaneEvent = roomplugins.PaneEvent
pub type WebPaneDecision = roomplugins.PaneDecision

pub fn (page MountedWeb) panes(plan WebPanePlan) !WebPaneView {
	_, view := page.collect(roomplugins.PanePlan(plan))!
	return WebPaneView(view)
}

// Return a proposed host layout edit or dispatch a live form command.
// A successful action consumes its projection. Refresh before the
// next gesture. Authentication, release and action grants are checked
// inside the original page lease, including after component callbacks.
pub fn (page MountedWeb) pane_event(event WebPaneEvent, fields map[string]string) !WebPaneDecision {
	mut instance := page.client.state.host.instance
	instance.enter()!
	defer { instance.work.done() }
	mut lease := page.lease
	lease.enter()!
	defer { lease.finish() }
	layout := lease.panes or { return error(unavailable) }
	edition := lease.pane_edition
	if !page.live(edition) || !lease.page.forms_current() || !page.live(edition) {
		lease.panes = none
		return error(unavailable)
	}
	e := roomplugins.PaneEvent(event)
	decision := layout.route(e) or { return error(unavailable) }
	if decision.kind == 'command' {
		handle := layout.command_handle(e) or { return error(unavailable) }
		lease.panes = none
		page.commit_submission(edition, handle, event.action, fields)!
	} else {
		if fields.len != 0 { return error(unavailable) }
		if decision.kind != 'ignore' { lease.panes = none }
	}
	if !page.live(edition) { return error(unavailable) }
	return WebPaneDecision(decision)
}
