module roomplugins

import strings

// Render a detached view for a trusted page host. All labels and errors
// come from the fixed switch schema. No principal, grant, path, server
// exception or stored free text is written to the page.
pub fn (p ModelPanel) html() !string {
	if words := p.visit.words {
		return group_markup(p.view()!, words, page_keys[page_kinds.index(p.visit.family.scope.kind)])
	}
	if p.visit.family.scope.kind == subagent_family { return p.subagent_html()! }
	docs := p.visit.family.scope.kind == docs_family
	family := if docs { 'docs' } else { 'model' }
	screen := p.view()!
	mut out := strings.new_builder(1300)
	if screen.form {
		out.write_string('<section data-${family}-tools-make="">')
	} else {
		out.write_string('<section data-${family}-tools-settings="" aria-busy="${screen.busy}">')
	}
	out.write_string(if docs { '<p>Agents can look up documentation for Vroom and its plugins.</p>' }
		else { '<p>Agents use the image and classifier models available from your model providers.</p>' })
	out.write_string('<ul data-${family}-tools-switches="">')
	for row in screen.rows {
		attribute := if docs || row.name == 'manage' { 'data-switch' } else { 'data-model-tools-switch' }
		out.write_string('<li><label><input type="checkbox" ${attribute}="${row.name}"')
		if !screen.form { out.write_string(' role="switch"') }
		out.write_string(' aria-label="${row.label}" aria-checked="${row.checked}"')
		out.write_string(if row.checked { ' checked data-checked=""' } else { ' data-unchecked=""' })
		if row.disabled { out.write_string(' disabled data-disabled=""') }
		out.write_string('><span>${row.label}</span><small>${row.description}</small></label></li>')
		if row.problem != '' {
			out.write_string('<li><p role="alert" data-error-line="">${row.problem}</p></li>')
		}
	}
	out.write_string('</ul>')
	if screen.form {
		out.write_string('<button type="button" data-things-make-go=""')
		if screen.submitting || screen.made || screen.rows.all(it.disabled) {
			out.write_string(' disabled')
		}
		out.write_string('>Make</button>')
		if screen.problem != '' {
			out.write_string('<p role="alert" data-error-line="">${screen.problem}</p>')
		}
	}
	out.write_string('</section>')
	return out.str()
}
