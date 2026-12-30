module auth

import encoding.html
import hashish.internal.contracts

fn form_button(op string, label string, item string, attrs string, browser bool, disabled bool) string {
	popup := if browser { ' data-popup' } else { '' }
	block := if disabled { ' disabled' } else { '' }
	return '<button type="button" data-action="' + op + '" data-item="' + html.escape(item) +
		'" ' + attrs + popup + block + '>' + html.escape(label) + '</button>'
}

fn form_link(address string, title string, attr string) string {
	return '<a target="_blank" rel="noopener noreferrer" referrerpolicy="no-referrer" ' + attr + ' href="' +
		html.escape(address) + '">' + html.escape(title) + '</a>'
}

fn (f &ProviderPageState) question_view(d ProviderDisplay) string {
	p := d.progress
	step := p.step
	if step.question == 'select' {
		mut content := '<fieldset data-providers-question="select"><legend>' + html.escape(step.label) + '</legend>'
		for item in step.choices {
			content += form_button('answer', item.label, item.id, 'data-providers-option="' + html.escape(item.id) + '"', false, p.pending)
		}
		return content + '</fieldset>'
	}
	stranded := d.need.unreachable != ''
	secret := step.question == 'secret'
	label := if stranded {
		"After signing in, your browser shows a page that can't load (" + d.need.unreachable + "). Copy that page's address and paste it here."
	} else if d.need.paste && !step.code_only {
		'Paste the address you ended up on'
	} else if step.label != '' {
		step.label
	} else {
		'Paste the return address'
	}
	kind := if secret { 'password' } else { 'text' }
	title := if stranded { 'Sign in' } else { 'Continue' }
	mut out := '<div data-providers-question="' + step.question + '">'
	if stranded { out += '<span class="promptNumber">2</span>' }
	out += '<label for="provider-input">' + html.escape(label) + '</label>'
	// The same question keeps its input, selection and visibility across
	// notice updates. A replacement receives a fresh DOM identity.
	out += '<div data-field="' + f.turn.str() + '-' + p.question.str() + '"><input id="provider-input" type="' + kind + '" ' +
		'placeholder="' + html.escape(step.placeholder) + '" data-providers-prompt="' + step.question + '" spellcheck="false" autocomplete="off" autocapitalize="off" maxlength="8192">'
	if secret { out += '<button type="button" data-toggle aria-pressed="false">Show</button>' }
	out += form_button('answer', title, '', 'data-providers-submit', false, p.pending)
	return out + '</div></div>'
}

fn (f &ProviderPageState) render_form(d ProviderDisplay) string {
	c := f.config
	p := d.progress
	step := p.step
	working := d.id != '' && !d.finished && !p.failed
	auto := f.layout(true) == 1
	press := if d.finished {
		'done'
	} else if working {
		'waiting'
	} else if f.picking {
		'choosing'
	} else {
		'rest'
	}
	here := working && (d.need.ask || step.url != '' || step.device != '' || (d.need.paste && f.expanded))
	mut content := '<section data-providers-sign-in="' + html.escape(c.flow) + '" data-press="' + press + '" data-asks-here="' + here.str() + '">'
	if f.picking || (c.style == 'choices' && !auto) || (c.style == 'button' && c.methods.len > 1) {
		content += '<fieldset><legend>How to sign in</legend>'
		for m in c.methods {
			choice := c.style == 'choices' || f.picking
			selected := m.id == d.method && (!choice || d.id != '')
			name := if f.picking {
				'data-providers-method-start'
			} else {
				'data-providers-method-item'
			}
			mut attrs := name + '="' + html.escape(m.id) + '" aria-pressed="' + selected.str() + '"'
			if choice && selected { attrs += ' aria-current="true"' }
			content += form_button(if choice { 'pick' } else { 'choose' }, m.label, m.id, attrs, choice && m.browser, p.pending || (choice && selected && working))
		}
		content += '</fieldset>'
	}
	browser := c.methods.any(it.id == d.method && it.browser)
	if d.id == '' && !f.picking && c.style != 'choices' {
		content += form_button('press', c.label, '', 'data-providers-start', browser && f.layout(false) == 1, false)
	}
	if d.finished { content += '<p role="status" data-providers-done>Signed in</p>' }
	if working {
		content += '<div data-providers-attempt="working">'
		if step.notice != '' { content += '<p role="status">' + html.escape(step.notice) + '</p>' }
		if step.url != '' {
			content += '<div class="openStep"><span class="promptNumber" aria-hidden="true">1</span>' +
				'<a target="_blank" rel="noopener noreferrer" referrerpolicy="no-referrer" data-providers-open href="' +
				html.escape(step.url) + '">Open ' + html.escape(c.name) + ' to sign in<span aria-hidden="true">↗</span></a></div>'
			if !d.need.ask { content += '<p role="status">Waiting for you to sign in…</p>' }
		} else if step.device != '' {
			content += form_link(step.verification, 'Open ' + c.name + ' on another device', 'data-providers-device')
			content += '<p>Enter this code</p><output data-providers-device-code>' + html.escape(step.device) + '</output>'
			content += '<button type="button" data-copy>Copy</button>'
		} else if !d.need.ask && step.notice == '' {
			content += '<p role="status">Signing in…</p>'
		}
		if d.need.ask { content += f.question_view(d) }
		content += '</div>'
		if d.need.help {
			if f.expanded {
				content += '<div data-providers-doesnt-work-ways>'
				if d.need.paste { content += f.question_view(d) }
				for option in step.alternatives {
					content += form_button('other', option.label, option.id, 'data-providers-other="' + html.escape(option.id) + '"', false, p.pending)
				}
			} else {
				content += form_button('help', "Doesn't work?", '', 'data-providers-doesnt-work', false, p.pending)
			}
		}
	}
	if p.failed {
		content += '<div data-providers-attempt="ended">'
		if step.url != '' { content += '<p>Open ' + html.escape(c.name) + ' to sign in</p>' }
		if step.notice != '' { content += '<p>' + html.escape(step.notice) + '</p>' }
	}
	if p.refusal != '' {
		content += '<p role="alert" data-error-line>' + html.escape(p.refusal) + '</p>'
	}
	if working && d.need.help && f.expanded { content += '</div>' }
	if p.failed {
		if p.detail != '' {
			content += '<p data-providers-detail>' + html.escape(p.detail) + '</p>'
		}
		content += '</div>'
		content += form_button('retry', 'Try again', '', 'data-providers-retry', browser && p.retry_option() == '', false)
	}
	if f.picking || (working && !auto) {
		content += form_button('cancel', 'Cancel', '', 'data-providers-cancel', false, false)
	}
	return content + '</section>'
}

fn (f &ProviderPageState) frame(d ProviderDisplay, unchanged bool) ProviderFrame {
	p := d.progress
	work := d.id != '' && !d.finished && !p.failed
	tab := contracts.provider_page_tab(d.id == f.own, work, p.step.url != '', p.step.device != '', p.step.question != '', false)
	return ProviderFrame{
		version: f.version
		turn:    f.turn
		markup:  if unchanged { '' } else { f.render_form(d) }
		tab:     tab
		address: if tab == 1 { p.step.url } else { '' }
		done:    if d.finished { d.id } else { '' }
		poll:    work
	}
}
