module roomplugins

import json2
import os
import rand

struct AddressRole {
mut:
	role string
	links int
}

fn panel_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-settings-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn panel_admin(_ bool) AddressGrant {
	return AddressGrant{'admin', true, true}
}

fn test_address_agent_canonical_names_and_refusal_are_atomic() ! {
	root := panel_root()!
	defer { os.rmdir_all(root) or {} }
	a := public_addresses(root, ['other.example'], panel_admin)!
	assert a.configure(AddressChange{add: ['  https://MÜNCHEN.Example.:0443/x  ', 'A.example:08443']})! ==
		['xn--mnchen-3ya.example', 'a.example:8443']
	assert address_host('mu\u0308nchen。example')! == 'xn--mnchen-3ya.example'
	for value in ['https://demo:password@a.example', '[::1]', '127.1', '0177.0.0.1',
		'0x7f000001', 'a.example:99999', 'ftp://a.b:00065536', 'file://a.example', 'a..example',
		'a%2eexample', 'a\n.example', 'a.example\\b', '-a.example', 'a'.repeat(4097)] {
		if _ := a.configure(AddressChange{add: ['first.example', value], remove: ['a.example:8443']}) {
			assert false, 'should refuse invalid input'
		} else {
			assert err.msg() == address_denied
		}
	}
	assert a.config()! == AddressConfig{['xn--mnchen-3ya.example', 'a.example:8443'], ['other.example']}
	assert a.configure(AddressChange{remove: ['https://München.example/path']})! == ['a.example:8443']
}

fn test_address_service_loses_grant_and_rejects_stale_approvals() ! {
	root := panel_root()!
	defer { os.rmdir_all(root) or {} }
	mut grant := &AddressRole{role: 'admin'}
	a := public_addresses(root, [], fn [mut grant] (_ bool) AddressGrant {
		return AddressGrant{grant.role, true, true}
	})!
	mut p := a.settings('a.example', false)!
	mut inherited := a.settings('a.example', true)!
	if _ := inherited.handle('input', 'a.example') { assert false }
	assert !inherited.html(address_english)!.contains('data-public-address-new')
	assert a.offer(false, false, address_english) == ''
	assert a.offer(true, true, address_english) == ''
	assert a.offer(true, false, address_english).contains('href="#settings/public-address"')
	p.handle('input', 'a.example')!
	first := p.handle('submit', '')!
	assert first.pending > 0 && a.config()!.hosts.len == 0
	assert p.resolve(first.pending, false)!.draft == 'a.example'
	next := p.handle('submit', '')!
	assert next.pending > first.pending
	if _ := p.resolve(first.pending, true) { assert false }
	assert p.view()!.pending == next.pending
	grant.role = 'viewer'
	if _ := p.resolve(next.pending, true) { assert false }
	assert p.view()!.draft == '' && !p.view()!.editable
	assert a.offer(true, false, address_english) == ''
	if _ := a.configure(AddressChange{add: ['a.example']}) { assert false }
	assert a.config()!.hosts.len == 0
	p.request_device_link(fn [mut grant] () ! { grant.links++ })!
	grant.role = 'unknown'
	if _ := p.request_device_link(fn [mut grant] () ! { grant.links++ }) { assert false }
	assert grant.links == 1
	grant.role = 'admin'
	if _ := p.resolve(next.pending, true) { assert false }
	assert a.config()!.hosts.len == 0
}

fn test_panel_keeps_pending_change_separate_from_new_draft() ! {
	root := panel_root()!
	defer { os.rmdir_all(root) or {} }
	a := public_addresses(root, [], panel_admin)!
	mut p := a.settings('a.example', false)!
	p.handle('input', 'https://A.example/path')!
	start := p.handle('submit', '')!
	assert start.change.add == ['a.example']
	assert p.view()!.change.add == ['a.example']
	p.handle('input', 'b.example')!
	assert p.handle('submit', '')!.pending == start.pending
	assert p.resolve(start.pending, true)!.draft == 'b.example'
	assert a.config()!.hosts == ['a.example']
	p.handle('input', '"><img src=a>')!
	assert p.handle('submit', '')!.problem == 'notHost'
	render := p.html(fn (key string, _ string) string {
		return if key == 'kindTitle' { '<custom>' } else { '' }
	})!
	assert !render.contains('<img') && !render.contains('<custom>') && render.contains('&lt;custom&gt;')
	assert render.contains('role="alert"')
}

fn test_address_slot_limit_and_competing_writers() ! {
	root := panel_root()!
	defer { os.rmdir_all(root) or {} }
	a := public_addresses(root, [], panel_admin)!
	b := public_addresses(root, [], panel_admin)!
	hosts := []string{len: 32, init: 'n${index}.example'}
	a.change(AddressChange{add: hosts})!
	mut p := a.settings('n0.example', false)!
	p.handle('input', 'too.example')!
	assert p.handle('submit', '')!.problem == 'tooMany'
	p.handle('change', 'n0.example')!
	p.handle('input', 'new.example')!
	one := p.handle('submit', 'n0.example')!
	assert one.pending > 0
	assert p.resolve(one.pending, true)!.view.hosts.len == 32
	assert a.admits('new.example') && !a.admits('n0.example')
	p.handle('change', 'n1.example')!
	p.handle('input', 'lost.example')!
	two := p.handle('submit', 'n1.example')!
	b.change(AddressChange{remove: ['n1.example']})!
	if _ := p.resolve(two.pending, true) { assert false }
	if _ := a.apply_addresses(two.change, true) { assert false }
	assert !a.admits('lost.example')
	p.handle('change', 'n2.example')!
	p.handle('input', 'taken.example')!
	three := p.handle('submit', 'n2.example')!
	b.change(AddressChange{add: ['taken.example']})!
	assert p.resolve(three.pending, true)!.problem == 'refused'
	assert a.admits('n2.example') && a.admits('taken.example')
}


// Private, line-oriented adapter for the immutable Pi tests. Every session
// gets a disposable root. No root path or external service is accepted.
struct AddressCommand {
	op string
	hosts []string
	other []string
	values []string
	role string
	here string
	inherited bool
	action string
	value string
	id int
	accepted bool
	delta AddressChange
}

struct AddressReply {
	state AddressScreen
	html string
	offer string
	denied bool
	device bool
	admit bool
	config AddressConfig
}

fn address_line() !AddressCommand {
	line := os.get_raw_line()
	if line.len == 0 { return AddressCommand{op:'quit'} }
	return json2.decode[AddressCommand](line, strict: true)!
}

fn address_reply[T](p T) {
	println(json2.encode(p))
	flush_stdout()
}

fn address_step(mut p AddressSettings, mut grant AddressRole, owner Addresses, q AddressCommand) !AddressReply {
	mut config := AddressConfig{}
	mut admit := false
	mut device := false
	match q.op {
		'view', 'open' {}
		'role' { grant.role = q.role }
		'handle' { p.handle(q.action, q.value)! }
		'resolve' { p.resolve(q.id, q.accepted)! }
		'device' {
			p.request_device_link(fn [mut grant] () ! { grant.links++ })!
			device = grant.links > 0
		}
		'change' { config = AddressConfig{hosts: p.store.change(q.delta)!} }
		'configure' { config = AddressConfig{hosts: p.store.configure(q.delta)!} }
		'config' { config = p.store.config()! }
		'admit' { admit = owner.admits(q.value) }
		'replace' { owner.change(AddressChange{q.hosts, owner.view()!.hosts})! }
		else { return error(address_denied) }
	}
	return AddressReply{
		state: p.view()!
		html: p.html(address_english)!
		offer: p.store.offer(true, false, address_english)
		device: device
		admit: admit
		config: config
	}
}

fn address_session(start AddressCommand) ! {
	root := panel_root()!
	defer { os.rmdir_all(root) or {} }
	owner := public_addresses(root, start.other, panel_admin)!
	owner.change(AddressChange{add: start.hosts})!
	mut grant := &AddressRole{role: start.role}
	holder := public_addresses(root, start.other, fn [mut grant] (_ bool) AddressGrant {
		return AddressGrant{grant.role, true, true}
	})!
	mut p := holder.settings(start.here, start.inherited)!
	mut q := start
	for {
		reply := address_step(mut p, mut grant, owner, q) or { AddressReply{denied: true} }
		address_reply(reply)
		q = address_line()!
		if q.op == 'close' { address_reply(true); break }
		if q.op == 'quit' { break }
	}
}

fn test_address_replay() ! {
	if os.getenv('HASHISH_ADDRESS_PIPE') != '1' { return }
	address_reply(true)
	for {
		q := address_line()!
		if q.op == 'quit' { return }
		if q.op == 'open' { address_session(q)!; continue }
		assert q.op in ['normalize', 'labels']
		mut values := []string{}
		for typed in q.values {
			if q.op == 'labels' {
				values << address_english(typed, q.value)
			} else {
				values << (address_host(typed) or { '' })
			}
		}
		address_reply(values)
	}
}
