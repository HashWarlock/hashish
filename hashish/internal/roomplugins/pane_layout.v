module roomplugins

// Pi layout pane-splits, pane-chips and pane-band (MIT, docs/vroom/PI-LICENSE).
// A reviewed host supplies ordered tab groups. A plugin cannot name a
// component it doesn't own. The mounted page supplies all visible content.
import hashish.internal.contracts
import hashish.internal.model
import json2

pub struct PaneSlot {
pub:
	plugin   string
	icon     string
	header   []string
	hosted   bool
	closable bool
	keep     bool
	unseen   bool
}

pub struct PaneGroup {
pub:
	id      string
	active  string
	pending string
	zoomed  bool
	end     string
	tabs    []PaneSlot
}

pub struct PanePlan {
pub:
	groups  []PaneGroup
	focused string
	phone   bool
}

pub struct PaneTab {
pub:
	pane     string
	title    string
	icon     string
	closable bool
	pending  bool
	unseen   bool
	active   bool
}

pub struct PaneBand {
pub:
	group   string
	tabs    []PaneTab
	end     string
	focused bool
}

pub struct PaneButton {
pub:
	action string
	label  string
	scope  string
	header bool
}

pub struct PaneBody {
pub:
	pane    string
	shown   bool
	lines   []string
	buttons []PaneButton
	summary string
	fields  []json2.Any
}

pub struct PaneView {
pub:
	layout   string
	revision i64
	phone    bool
	focused  string
	bands    []PaneBand
	bodies   []PaneBody
}

struct PagePanel {
	item PaneSlot
	part map[string]json2.Any
	form map[string]json2.Any
}

@[noinit]
pub struct PaneLayout {
	view   PaneView
	panels map[string]PagePanel
}

fn (plan PanePlan) validate() ! {
	if plan.groups.len > 32 || (plan.focused != '' && !failure_label(plan.focused)) {
		return error(report_denied)
	}
	mut zoomed := false
	mut ids := map[string]bool{}
	mut slots := map[string]bool{}
	for group in plan.groups {
		if group.id in ids || !form_key(group.id) || group.tabs.len > 48 - slots.len
			|| (group.zoomed && zoomed) || (group.end != '' && !form_label(group.end)) {
			return error(report_denied)
		}
		ids[group.id] = true
		zoomed = zoomed || group.zoomed
		for tab in group.tabs {
			if !failure_label(tab.plugin) || tab.plugin in slots || tab.header.len > 4
				|| (tab.icon != '' && !form_label(tab.icon)) {
				return error(report_denied)
			}
			for i, key in tab.header {
				if !form_key(key) || key in tab.header[..i] { return error(report_denied) }
			}
			slots[tab.plugin] = true
		}
		for id in [group.active, group.pending] {
			if id != '' && !group.tabs.any(it.plugin == id) { return error(report_denied) }
		}
	}
}

fn (p PagePanel) body(shown bool) PaneBody {
	id := p.item.plugin
	if !shown { return PaneBody{ pane: id } }
	mut buttons := []PaneButton{}
	for raw in model.field(p.form, 'buttons').as_array() {
		button := raw.as_map()
		action := model.str_field(button, 'key')
		if model.field(button, 'disabled') != json2.Any(false) { continue }
		header := action in p.item.header
		scope := if p.item.hosted && !header { 'view ' } else { 'pane ' }
		buttons << PaneButton{action, model.str_field(button, 'label'), scope + id, header}
	}
	return PaneBody{
		pane:    id
		shown:   true
		lines:   model.field(p.part, 'lines').as_array().map(it.str())
		buttons: buttons
		summary: model.str_field(p.form, 'summary')
		fields:  model.field(p.form, 'fields').as_array().clone()
	}
}

// Filter unlisted components before computing fallback focus. Tabs keep
// their tree order. On phones there is one strip and one visible body.
// On desktop a zoom hides other groups without destroying their mounts.
fn compose_panes(plan PanePlan, layout string, revision i64, parts []json2.Any,
	forms map[string]json2.Any) !PaneLayout {
	plan.validate()!
	if !form_key(layout) || revision < 1 || revision > 9007199254740991 {
		return error(report_denied)
	}
	mut listed := map[string]json2.Any{}
	for part in parts {
		id := model.str_field(part.as_map(), 'plugin')
		if id in listed || !failure_label(id) { return error(report_denied) }
		listed[id] = part
	}
	mut panels := map[string]PagePanel{}
	mut groups := map[string]string{}
	mut active := map[string]string{}
	mut first_active := ''
	mut first := ''
	mut zoom := ''
	for group in plan.groups {
		mut fallback := ''
		for slot in group.tabs {
			item := listed[slot.plugin] or { continue }
			id := slot.plugin
			part := item.as_map()
			raw := forms[id] or { model.field(part, 'form') }
			panels[id] = PagePanel{slot, part, raw.as_map()}
			groups[id] = group.id
			if fallback == '' { fallback = id }
			if first == '' { first = id }
		}
		if fallback == '' { continue }
		explicit := groups[group.active] == group.id
		active[group.id] = if explicit { group.active } else { fallback }
		if explicit && first_active == '' { first_active = group.active }
		if group.zoomed { zoom = group.id }
	}
	focus := if plan.focused in panels && (plan.phone || active[groups[plan.focused]] == plan.focused) {
		plan.focused
	} else if plan.phone {
		if first_active != '' { first_active } else { first }
	} else {
		''
	}
	// A focused tab in another group ends zoom on the next host edit.
	if focus != '' && groups[focus] != zoom { zoom = '' }
	mut bands := []PaneBand{}
	mut strip := []PaneTab{}
	mut last := ''
	mut bodies := []PaneBody{}
	for group in plan.groups {
		id := group.id
		if id !in active { continue }
		outside := zoom != '' && zoom != id
		mut tabs := []PaneTab{}
		mut kept := []PaneBody{}
		for slot in group.tabs {
			pane := slot.plugin
			panel := panels[pane] or { continue }
			selected := pane == focus
			in_use := pane == active[id]
			state := contracts.host_body(true, plan.phone, selected, in_use, outside, slot.keep)
			if state != 0 {
				body := panel.body(state == 2)
				if plan.phone || in_use { bodies << body } else { kept << body }
			}
			tab := PaneTab{pane, model.str_field(panel.part, 'title'), slot.icon, slot.closable, pane == group.pending, slot.unseen, if plan.phone {
				selected
			} else {
				in_use
			}}
			if plan.phone {
				strip << tab
				if selected { last = group.end }
			} else {
				tabs << tab
			}
		}
		bodies << kept
		if !plan.phone && !outside { bands << PaneBand{id, tabs, group.end, groups[focus] == id} }
	}
	if plan.phone && strip.len > 0 { bands << PaneBand{groups[focus], strip, last, true} }
	view := PaneView{layout, revision, plan.phone, focus, bands, bodies}
	if json2.encode(view).len > 131072 { return error(report_denied) }
	return PaneLayout{view, panels}
}

pub fn (frame PageResult) panes(plan PanePlan, layout string, revision i64,
	forms map[string]json2.Any) !PaneLayout {
	return compose_panes(plan, layout, revision, frame.public_parts()!, forms)!
}

// Copy the projection at the JSON boundary. No internal form handles,
// failed diagnostics or content for retained hidden bodies are included.
pub fn (p PaneLayout) projection() !PaneView {
	return json2.decode[PaneView](json2.encode(p.view), strict: true)!
}
