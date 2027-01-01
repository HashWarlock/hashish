module hashish

import os
import rand

fn test_address_grant_is_bound_to_the_host() ! {
	root := os.join_path(os.temp_dir(), 'vroom-public-address-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	owner := vroom_addresses(root, ['relay.example'], fn (_ bool) VroomAddressGrant {
		return VroomAddressGrant{role: 'admin', live: true, approved: true}
	})!
	owner.change(VroomAddressChange{add: ['review.example']})!
	viewer := vroom_addresses(root, ['relay.example'], fn (_ bool) VroomAddressGrant {
		return VroomAddressGrant{role: 'viewer', live: true, approved: true}
	})!
	if _ := viewer.change(VroomAddressChange{remove: ['review.example']}) { assert false }
	assert viewer.view()!.origin == 'https://review.example'
	assert owner.admits('review.example') && owner.admits('relay.example')
	assert !owner.admits('unapproved.example')
}

fn test_oauth_host_api_returns_no_code_after_shutdown() ! {
	r := vroom_oauth_returns()
	attempt := r.begin('https://sign-in.example/return', chan int{})!
	r.close()
	assert attempt.response() == none
	assert r.receive('GET','https://sign-in.example','/return','state=' + attempt.state + '&code=ignored') == 'invalid'
}

fn add_host_as_agent(owner VroomAddresses, input string) bool {
	owner.configure(VroomAddressChange{add: [input]}) or { return false }
	return true
}

fn test_address_agent_and_settings_share_authorized_state() ! {
	root := os.join_path(os.temp_dir(), 'vroom-address-tools-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	a := vroom_addresses(root, ['relay.example'], fn (_ bool) VroomAddressGrant {
		return VroomAddressGrant{role: 'admin', live: true, approved: true}
	})!
	assert vroom_address_host('https://One.example:0443/x')! == 'one.example'
	assert a.offer(true, false, vroom_address_english).contains('Add a host name')
	mut page := a.settings('one.example', false)!
	page.handle('input', 'https://One.example/x')!
	first := page.handle('submit', '')!
	assert !a.admits('one.example')
	page.resolve(first.pending, true)!
	left := spawn add_host_as_agent(a, 'https://B.example/x')
	right := spawn add_host_as_agent(a, 'C.example:08443')
	saved_left := left.wait()
	saved_right := right.wait()
	assert saved_left && saved_right
	assert a.config()!.hosts.sorted() == ['b.example', 'c.example:8443', 'one.example']
	panel := page.html(vroom_address_english)!
	assert panel.contains('This page') && panel.contains('c.example:8443')
	assert panel.contains('Other plugins allow: relay.example.')
	page.handle('remove', 'one.example')!
	assert page.html(vroom_address_english)!.contains('This page stops working')
	pending := page.handle('submit', 'one.example')!
	assert page.resolve(pending.pending, true)!.view.hosts.len == 2
	assert !a.admits('one.example')
}
