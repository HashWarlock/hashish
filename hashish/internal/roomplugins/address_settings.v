module roomplugins

import encoding.utf8
import hashish.internal.contracts

// One editor belongs to one signed-in page. The trusted host serializes
// events, obtains roles from Addresses and keeps this value off the wire.
@[noinit]
pub struct AddressSettings {
	store     Addresses
	here      string
	inherited bool
mut:
	draft    string
	target   string
	edit     string
	mode     string
	problem  string
	serial   int
	pending  int
	sent     string
	change   AddressChange
}

pub struct AddressScreen {
pub:
	view     AddressView
	here     string
	editable bool
	draft    string
	target   string
	edit     string
	mode     string
	problem  string
	pending  int
	change   AddressChange
}

pub fn (a Addresses) settings(here string, inherited bool) !AddressSettings {
	// The page authority is for the warning only. Neither the authority
	// nor the fact that the page loaded is evidence of edit access.
	if here.len > 512 || !utf8.validate_str(here) { return error(address_denied) }
	a.view()!
	return AddressSettings{store: a, here: here.to_lower_ascii(), inherited: inherited, mode: 'add'}
}

fn (mut p AddressSettings) dismiss() {
	p.pending = 0
	p.sent = ''
	p.change = AddressChange{}
	p.mode = 'add'
	p.target = ''
	p.edit = ''
	p.problem = ''
}

pub fn (mut p AddressSettings) view() !AddressScreen {
	row := p.store.view() or {
		p.dismiss()
		p.draft = ''
		return error(address_denied)
	}
	editable := !p.inherited && p.store.allowed(true)
	if !editable || (p.mode != 'add' && p.target !in row.hosts) {
		p.dismiss()
		if !editable { p.draft = '' }
	}
	// A host rendering the pending change cannot mutate the saved intent.
	delta := AddressChange{p.change.add.clone(), p.change.remove.clone()}
	return AddressScreen{row, p.here, editable, p.draft, p.target, p.edit, p.mode,
		p.problem, p.pending, delta}
}

fn (mut p AddressSettings) prepare(row AddressScreen) ! {
	mode := ['add', 'change', 'remove'].index(p.mode) + 1
	value := if mode == 1 { p.draft } else { p.edit }
	name := address_host(value) or { '' }
	result := contracts.address_intent(mode, row.editable, p.pending != 0,
		p.target in row.view.hosts, value.trim_space() == '', name != '', name == p.target,
		name in row.view.hosts, row.view.hosts.len)
	match result {
		0 { return }
		1 {
			if p.serial >= 2147483647 { return error(address_denied) }
			p.serial++
			p.pending = p.serial
			p.sent = value
			p.problem = ''
			p.change = AddressChange{
				add: if mode == 3 { []string{} } else { [name] }
				remove: if mode == 1 { []string{} } else { [p.target] }
			}
		}
		2 { p.problem = 'notHost' }
		3 { p.problem = 'already' }
		else { p.problem = 'tooMany' }
	}
}

// 'input' edits the active field. 'change' and 'remove' open confirmation
// for an existing host. 'submit' prepares one change, never a write.
// An add in flight permits the next draft but never a second submission.
pub fn (mut p AddressSettings) handle(action string, value string) !AddressScreen {
	row := p.view()!
	if !row.editable || value.len > 4096 || !utf8.validate_str(value)
		|| value.bytes().any(it < 32 || it == 127) { return error(address_denied) }
	if p.pending != 0 && (action != 'input' || p.mode != 'add') { return row }
	match action {
		'input' {
			if p.mode == 'remove' { return error(address_denied) }
			if p.mode == 'add' { p.draft = value } else { p.edit = value }
			p.problem = ''
		}
		'change', 'remove' {
			if p.mode != 'add' || value !in row.view.hosts { return error(address_denied) }
			p.target = value
			p.edit = value
			p.mode = action
			p.problem = ''
		}
		'cancel' { p.dismiss() }
		'submit' {
			if value != p.target { return error(address_denied) }
			p.prepare(row)!
		}
		else { return error(address_denied) }
	}
	return p.view()!
}

// Only the host completes the exact prepared request. A cancelled approval,
// stale reply or changed grant cannot authorize a write. Refusals keep the
// active draft and never include a provider's diagnostic in the page.
pub fn (mut p AddressSettings) resolve(id int, accepted bool) !AddressScreen {
	row := p.view()!
	if id <= 0 || id != p.pending { return error(address_denied) }
	ready := contracts.address_finish(p.pending, id, row.editable, accepted)
	mut saved := false
	if ready {
		if _ := p.store.apply_addresses(p.change, true) { saved = true }
	}
	if contracts.address_clear_draft(p.mode == 'add', saved, p.sent == p.draft) {
		p.draft = ''
	}
	if saved {
		p.dismiss()
	} else {
		p.sent = ''
		p.change = AddressChange{}
		p.pending = 0
		p.problem = 'refused'
	}
	return p.view()!
}

// The signed-in host owns the current origin and device pairing service.
// Neither the editor nor the settings renderer mints or keeps a link.
pub fn (mut p AddressSettings) request_device_link(request fn () !) ! {
	p.view()!
	request()!
}
