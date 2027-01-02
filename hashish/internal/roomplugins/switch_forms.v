module roomplugins

import encoding.html
import hashish.internal.contracts
import strings

// Resolve message keys during setup. Only plain text crosses this boundary.
pub type SwitchText = fn (string, string) !string

pub fn (f ToolFamily) grouped_panel() bool {
	return f.scope.kind in brokered_families || f.scope.kind == mail_family
}

struct SwitchCopy {
	title string
	note  string
	make  string
	rows  []SwitchKey
}

fn switch_copy(kind string, text SwitchText) !SwitchCopy {
	schema := switch_group(kind)!
	mut rows := []SwitchKey{}
	for entry in schema.rows {
		ns := if entry.name == 'manage' { 'pi.harness' } else { schema.plugin }
		rows << SwitchKey{
			name:    entry.name
			label:   text(ns, entry.label)!
			line:    if entry.line == '' { '' } else { text(ns, entry.line)! }
			heading: if entry.heading == '' { '' } else { text(ns, entry.heading)! }
		}
	}
	return SwitchCopy{
		title: text(schema.plugin, schema.title)!
		note:  text(schema.plugin, schema.note)!
		make:  text('pi.things.page', 'make')!
		rows:  rows
	}
}

// A host resolves the parent once. A later change to its choices must not
// silently overwrite a draft. Recheck the destination on every action.
pub fn (f ToolFamily) override_form(parent ?ToolFamily, prefill ?[]string, current fn () i64, text SwitchText) !ModelPanel {
	issued := current()
	if issued <= 0 { return error(tool_denied) }
	words := switch_copy(f.scope.kind, text)!
	mut ancestor := ?ToolFamily(none)
	if origin := parent { ancestor = origin.for_visit(issued, current) }
	form := f.for_visit(issued, current).new_panel(false, true, ancestor, prefill, words)!
	if current() != issued {
		form.close()
		return error(tool_denied)
	}
	return form
}

// Receive all checked inputs from a single authenticated Make submission.
// A bad input must not partially update the previous draft. Validation,
// replacement and queuing use one visit and a single critical section.
pub fn (p ModelPanel) submit_checked(checked []string) !ModelEdit {
	v := p.visit
	if !v.form || v.words == none || checked.len > v.submit || checked.any(it.len > 64) {
		return error(tool_denied)
	}
	names := v.family.switches()
	off := names.filter(it !in checked)
	if !contracts.switch_choices(names.len, checked.len, names.len - off.len, v.form, !v.read_only) {
		return error(tool_invalid)
	}
	return p.queue('', false, off)!
}

fn group_markup(state ModelScreen, text SwitchCopy, key string) string {
	mut out := strings.new_builder(3200)
	mode := if state.form { 'make' } else { 'settings' }
	out.write_string('<fieldset data-switches-${mode} aria-busy="${state.busy || state.submitting}"><legend>' +
		html.escape(text.title) + '</legend><p>' + html.escape(text.note) + '</p>')
	for i, row in state.rows {
		heading := text.rows[i].heading
		if i == 0 || heading != '' {
			if i != 0 { out.write_string('</ul>') }
			if heading != '' { out.write_string('<h3>' + html.escape(heading) + '</h3>') }
			out.write_string('<ul data-switches>')
		}
		mark := if row.checked { ' data-checked' } else { ' data-unchecked' }
		locked := if row.disabled { ' disabled data-disabled' } else { '' }
		attrs := ' data-switch="${row.name}"' + mark + locked
		label := html.escape(row.label)
		out.write_string('<li>')
		if state.form {
			on := if row.checked { ' checked' } else { '' }
			out.write_string('<label><input type="checkbox" role="checkbox" name="enabled" value="${row.name}"' +
				attrs + on + '>' + label + '</label>')
		} else {
			direction := if row.checked { 'off' } else { 'on' }
			value := key + '.' + row.name + '.' + direction
			markup := if row.checked { '☑' } else { '☐' }
			out.write_string('<span aria-hidden="true">' + markup + '</span> ')
			out.write_string('<label><button type="submit" name="setting" value="${value}" role="switch"' +
				' aria-checked="${row.checked}"' + attrs + '>' + label + '</button></label>')
		}
		if row.description != '' { out.write_string('<p>' + html.escape(row.description) + '</p>') }
		if row.problem != '' {
			out.write_string('<p role="alert">' + html.escape(row.problem) + '</p>')
		}
		out.write_string('</li>')
	}
	out.write_string('</ul>')
	if state.form {
		locked := if state.submitting || state.made || state.rows.any(it.disabled) {
			' disabled'
		} else {
			''
		}
		out.write_string('<button type="submit" name="action" value="make" data-things-make-go' +
			locked + '>' + html.escape(text.make) + '</button>')
		if state.problem != '' {
			out.write_string('<p role="alert">' + html.escape(state.problem) + '</p>')
		}
	}
	out.write_string('</fieldset>')
	return out.str()
}
