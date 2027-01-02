module roomplugins

import encoding.html
import hashish.internal.contracts
import strings

const page_kinds = [docs_family, model_family, subagent_family, places_family, review_family,
	control_family, terminal_family, mail_family]
const page_titles = ['Documentation', 'Models', 'Subagents', 'Places and things', 'Review tools',
	'Plugin tools', 'Terminal tools', 'Agent to agent']
const page_keys = ['docs', 'models', 'subagents', 'places', 'review', 'plugins', 'terminals', 'messages']

struct ToolSection {
	index int
	panel ModelPanel
}

@[noinit]
pub struct ToolSettingsPage {
	sections []ToolSection
	issued   i64
	current  fn () i64 @[required]
}

// Use only families selected by the authenticated host. current returns
// the session generation and changes on sign-out or grant replacement.
pub fn tool_settings_page(families []ToolFamily, read_only bool, current fn () i64) !ToolSettingsPage {
	return settings_with_labels(families, read_only, current, none)!
}

fn (family ToolFamily) for_visit(issued i64, current fn () i64) ToolFamily {
	origin := family.host
	return ToolFamily{
		...family
		host: ToolHost{
			authorize: fn [origin, issued, current] (q ToolCheck) ToolAccess {
				if current() != issued { return ToolAccess{} }
				grant := origin.authorize(q)
				if current() != issued { return ToolAccess{} }
				return grant
			}
			settle: fn [origin, issued, current] (q ToolCheck) ! {
				if current() != issued { return error(tool_denied) }
				wait := origin.settle or { return error(tool_denied) }
				wait(q)!
				if current() != issued { return error(tool_denied) }
			}
		}
	}
}

pub fn settings_with_labels(families []ToolFamily, read_only bool, current fn () i64, words ?SwitchText) !ToolSettingsPage {
	if families.len == 0 || families.len > page_kinds.len { return error(tool_denied) }
	base := families[0]
	issued := current()
	if issued <= 0 { return error(tool_denied) }
	mut sections := []ToolSection{}
	mut ready := false
	defer {
		if !ready {
			for section in sections { section.panel.close() }
		}
	}
	for family in families {
		scope := family.scope
		i := page_kinds.index(scope.kind)
		if !contracts.tool_page_scope(!scope.agent, scope.principal == base.scope.principal,
			family.root == base.root, scope.product == base.scope.product, scope.room == base.scope.room,
			i >= 0, sections.any(it.index == i)) {
			return error(tool_denied)
		}
		bound := family.for_visit(issued, current)
		if read := words {
			if scope.kind !in [model_family, subagent_family] {
				labels := switch_copy(scope.kind, read)!
				sections << ToolSection{i, bound.new_panel(read_only, false, none, none, labels)!}
				continue
			}
		}
		sections << ToolSection{i, bound.switch_panel(read_only)!}
	}
	if current() != issued { return error(tool_denied) }
	ready = true
	return ToolSettingsPage{sections, issued, current}
}

pub fn (p ToolSettingsPage) close() {
	for section in p.sections { section.panel.close() }
}

// The trusted host wraps this fragment in a protected POST form. Only the
// activated button submits a value, including when labels repeat.
pub fn (p ToolSettingsPage) html() !string {
	mut out := strings.new_builder(3000)
	for section in p.sections {
		state := section.panel.view()!
		if words := section.panel.visit.words {
			out.write_string(group_markup(state, words, page_keys[section.index]))
			continue
		}
		title := page_titles[section.index]
		out.write_string('<fieldset aria-busy="${state.busy}"><legend>${title}</legend>')
		for row in state.rows {
			direction := if row.checked { 'off' } else { 'on' }
			status := if row.checked { 'On' } else { 'Off' }
			key := page_keys[section.index] + '.' + row.name + '.' + direction
			block := if row.disabled { ' disabled' } else { '' }
			out.write_string('<button type="submit" name="setting" value="${key}" role="switch"' +
				' aria-checked="${row.checked}"${block}>' + html.escape(row.label) +
				'<span aria-hidden="true"> ${status}</span></button>')
			if row.description != '' {
				out.write_string('<p>' + html.escape(row.description) + '</p>')
			}
			if row.problem != '' {
				out.write_string('<p role="alert">' + html.escape(row.problem) + '</p>')
			}
		}
		out.write_string('</fieldset>')
	}
	if p.current() != p.issued { return error(tool_denied) }
	return out.str()
}

// Pass exactly one submitted setting. The host must reject duplicate fields
// and must never select the visit from the submitted control.
pub fn (p ToolSettingsPage) start(value string) !ModelEdit {
	if value.len > 64 || p.current() != p.issued { return error(tool_denied) }
	fields := value.split('.')
	if fields.len != 3 || fields[2] !in ['on', 'off'] { return error(tool_invalid) }
	desired := fields[2] == 'on'
	for section in p.sections {
		if page_keys[section.index] != fields[0] { continue }
		for row in section.panel.view()!.rows {
			if row.name != fields[1] { continue }
			if !contracts.tool_page_change(p.issued, p.current(), !row.disabled, row.checked, desired) {
				return error(tool_denied)
			}
			return section.panel.start(row.name, desired)!
		}
	}
	return error(tool_invalid)
}
