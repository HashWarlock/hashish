module roomplugins

import hashish.internal.contracts
import hashish.internal.model

// A gesture carries its origin and target layout IDs. A mismatch is
// never interpreted as an external drop. Both IDs come from the trusted
// DOM adapter. Neither is a grant or a reference to a form.
pub struct PaneEvent {
pub:
	layout   string
	revision i64
	kind     string
	pane     string
	action   string
	header   bool
	target   string
	group    string
	before   string
	edge     string
	touch    bool
	dx       int
	dy       int
}

pub struct PaneDecision {
pub:
	kind    string = 'ignore'
	pane    string
	history string
	scope   string
	group   string
	before  string
	edge    string
	closed  []string
}

fn (p PaneLayout) band(id string) !PaneBand {
	for band in p.view.bands {
		if band.tabs.any(it.pane == id) { return band }
	}
	return error(report_denied)
}

fn (p PaneLayout) shown(id string) bool {
	return p.view.bodies.any(it.pane == id && it.shown)
}

fn (p PaneLayout) command(id string, e PaneEvent) !PaneDecision {
	panel := p.panels[id] or { return error(report_denied) }
	for body in p.view.bodies {
		if body.pane != id { continue }
		for b in body.buttons {
			if contracts.host_command(body.shown, e.header, panel.item.hosted, b.header, b.action == e.action) == 0 {
				continue
			}
			return PaneDecision{ kind: 'command', pane: id, scope: b.scope }
		}
	}
	return error(report_denied)
}

// A route is a proposed change. The owner applies edits through its
// normal permission-checked store. Commands use the original page form
// and must pass its live grant check immediately before the transition.
pub fn (p PaneLayout) route(e PaneEvent) !PaneDecision {
	v := p.view
	if !contracts.host_event(true, e.layout == v.layout, v.revision, e.revision, true) {
		return error(report_denied)
	}
	id := if e.kind == 'command' && e.pane == '' && !e.header { v.focused } else { e.pane }
	band := p.band(id)!
	mut at := -1
	for i, tab in band.tabs {
		if tab.pane == id { at = i }
	}
	if at < 0 { return error(report_denied) }
	match e.kind {
		'command' { return p.command(id, e)! }
		'press' {
			if !p.shown(id) { return error(report_denied) }
			if id == v.focused || v.phone { return PaneDecision{} }
			return PaneDecision{ kind: 'focus', pane: id, history: 'replace' }
		}
		'tab' {
			if id == v.focused { return PaneDecision{} }
			return PaneDecision{ kind: 'activate', pane: id, history: 'push' }
		}
		'keep' {
			if !band.tabs[at].pending { return PaneDecision{} }
			return PaneDecision{ kind: 'keep', pane: id }
		}
		'close' {
			op := ['', 'closeTab', 'closeOthers', 'closeRight', 'closeAll'].index(e.action)
			if op <= 0 { return error(report_denied) }
			mut closed := []string{}
			for i, tab in band.tabs {
				if contracts.host_close(op, at, i, band.tabs.len, tab.closable) {
					closed << tab.pane
				}
			}
			if closed.len == 0 { return PaneDecision{} }
			return PaneDecision{ kind: 'close', closed: closed }
		}
		'swipe' {
			step := contracts.host_swipe(e.target == v.layout && id == v.focused, v.phone, e.touch, e.dx, e.dy)
			if step == 0 || at + step < 0 || at + step >= band.tabs.len { return PaneDecision{} }
			return PaneDecision{ kind: 'activate', pane: band.tabs[at + step].pane, history: 'push' }
		}
		'drop' {
			on_bar := e.edge == 'tabs'
			edge := ['center', 'left', 'right', 'top', 'bottom'].index(e.edge)
			for other in v.bands {
				if other.group != e.group { continue }
				if e.before != '' && (!on_bar || !other.tabs.any(it.pane == e.before)) {
					return error(report_denied)
				}
				edit := contracts.host_drop(e.target == v.layout, !v.phone, true, band.group == e.group, on_bar, edge)
				if edit == 2 {
					return PaneDecision{ kind: 'split', pane: id, group: e.group, edge: e.edge }
				}
				if edit == 1 {
					return PaneDecision{ kind: 'move', pane: id, group: e.group, before: e.before }
				}
			}
			return PaneDecision{}
		}
		else { return error(report_denied) }
	}
}

// Used only by the signed-in test host. The browser never chooses a
// stored handle. Hidden bodies have no actionable controls.
pub fn (p PaneLayout) command_handle(e PaneEvent) !string {
	decision := p.route(e)!
	if decision.kind != 'command' { return error(report_denied) }
	panel := p.panels[decision.pane] or { return error(report_denied) }
	handle := model.str_field(panel.form, 'handle')
	if handle.len != 48 { return error(report_denied) }
	return handle
}
