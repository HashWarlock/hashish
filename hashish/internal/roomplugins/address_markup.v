module roomplugins

import encoding.html
import hashish.internal.contracts
import strings

// A translated catalog can override the wording. The host receives no HTML
// from the catalog. In particular a host name is never used as a link.
pub type AddressText = fn (string, string) string

pub fn address_english(key string, value string) string {
	return match key {
		'kindTitle' { 'Public address' }
		'tickRead' { 'Read' }
		'tickEdit' { 'Edit' }
		'help' { 'Add the host names your proxy or tunnel forwards to Vroom.' }
		'hosts' { 'Host names' }
		'none' { 'None yet.' }
		'add' { 'Add' }
		'current' { 'This page' }
		'change' { 'Change ' + value }
		'remove' { 'Remove ' + value }
		'removeTitle' { 'Remove ' + value + '?' }
		'removeText' { 'Vroom will stop accepting requests for this name.' }
		'removeHere' { 'This page stops working as soon as you remove this name. Open Vroom on another host to continue.' }
		'removeAct' { 'Remove' }
		'editTitle' { 'Change host name' }
		'editText' { 'Vroom will stop accepting requests for the old name.' }
		'editHere' { 'This page stops working once it changes. Open Vroom at the new name to continue.' }
		'hostName' { 'Host name' }
		'save' { 'Save' }
		'cancel' { 'Cancel' }
		'others' { 'Other plugins allow: ' + value + '.' }
		'onlyLocal' { 'Localhost is always available.' }
		'notHost' { 'Not a host name. Try example.com or example.com:8443.' }
		'already' { 'Already in the list.' }
		'tooMany' { 'At most 32 host names.' }
		'signInElsewhere' { 'Sign in from another device' }
		'offerHost' { 'Add a host name for other devices to reach Vroom through a proxy or tunnel.' }
		'offerOpen' { 'Add a host name' }
		'refused' { 'Change refused. Review the host name and try again.' }
		'device' { 'Sign in another browser on this device' }
		else { '' }
	}
}

fn (t AddressText) label(key string, value string) string {
	text := t(key, value)
	return html.escape(if text == '' { address_english(key, value) } else { text })
}

pub fn (a Addresses) offer(ready bool, inside bool, t AddressText) string {
	editable := ready && !inside && a.allowed(false) && a.allowed(true)
	if !contracts.address_offer(ready, inside, editable) { return '' }
	return '<aside data-public-address-offer><p>' + t.label('offerHost', '') +
		'</p><a href="#settings/public-address">' + t.label('offerOpen', '') + '</a></aside>'
}

fn address_disabled(disabled bool, busy bool) string {
	if busy { return ' disabled data-disabled aria-busy="true"' }
	return if disabled { ' disabled data-disabled' } else { '' }
}

// The page host binds the forms and data-action controls to handle().
// It supplies the session and dispatches the device control separately.
pub fn (mut p AddressSettings) html(t AddressText) !string {
	s := p.view()!
	active := s.pending > 0
	mut out := strings.new_builder(1536)
	out.write_string('<section data-public-address aria-labelledby="address-title"><h2 id="address-title">' +
		t.label('kindTitle', '') + '</h2><p>' + t.label('help', '') + '</p><h3>' +
		t.label('hosts', '') + '</h3>')
	if s.view.hosts.len == 0 { out.write_string('<p>' + t.label('none', '') + '</p>') }
	out.write_string('<ul>')
	for host in s.view.hosts {
		name := html.escape(host)
		out.write_string('<li data-public-address-host="${name}"><span>${name}</span>')
		if host == s.here {
			out.write_string('<small aria-current="page">' + t.label('current', '') + '</small>')
		}
		if s.editable {
			locked := address_disabled(s.mode != 'add' || active, false)
			out.write_string('<button type="button" data-action="change" data-public-address-change-open="${name}" aria-label="' +
				t.label('change', host) + '"${locked}>' + t.label('change', host) + '</button>')
			out.write_string('<button type="button" data-action="remove" aria-label="' +
				t.label('remove', host) + '"${locked}>' + t.label('remove', host) + '</button>')
		}
		out.write_string('</li>')
	}
	out.write_string('</ul>')
	alert := if s.problem == '' { '' } else { '<p role="alert">' + t.label(s.problem, '') + '</p>' }
	if s.editable {
		busy := s.mode == 'add' && active
		blocked := address_disabled(s.draft.trim_space() == '' || s.mode != 'add', busy)
		out.write_string('<form data-address-add><input data-public-address-new autocomplete="off" aria-label="' +
			t.label('hostName', '') + '" value="' + html.escape(s.draft) + '"' +
			address_disabled(s.mode != 'add', false) + '><button type="submit"${blocked}>' +
			t.label('add', '') + '</button></form>')
		if s.mode == 'add' { out.write_string(alert) }
	}
	others := if s.view.others.len == 0 { t.label('onlyLocal', '') } else { t.label('others', s.view.others.join(', ')) }
	out.write_string('<p>${others}</p><h3>' + t.label('signInElsewhere', '') +
		'</h3><button type="button" data-action="device">' + t.label('device', '') + '</button>')
	if s.mode != 'add' {
		changing := s.mode == 'change'
		here := s.target == s.here
		name := html.escape(s.target)
		title := t.label(if changing { 'editTitle' } else { 'removeTitle' }, s.target)
		message := (if changing { 'edit' } else { 'remove' }) + if here { 'Here' } else { 'Text' }
		out.write_string('<dialog open aria-labelledby="address-confirm"><form data-public-address-${s.mode}="${name}"><h3 id="address-confirm">${title}</h3><p>' +
			t.label(message, '') + '</p>')
		mut unchanged := false
		if changing {
			normalized := address_host(s.edit) or { '' }
			unchanged = s.edit.trim_space() == '' || normalized == s.target
			out.write_string('<input data-public-address-changed autocomplete="off" autocapitalize="none" spellcheck="false" autofocus aria-label="' +
				t.label('hostName', '') + '" value="' + html.escape(s.edit) + '"' +
				if active { ' readonly>' } else { '>' })
		}
		out.write_string(alert + '<button type="button" data-action="cancel" data-things-confirm-cancel' +
			address_disabled(active, false) + '>' + t.label('cancel', '') + '</button><button type="submit"' +
			address_disabled(unchanged, active) + '>' + t.label(if changing { 'save' } else { 'removeAct' }, '') +
			'</button></form></dialog>')
	}
	out.write_string('</section>')
	return out.str()
}
