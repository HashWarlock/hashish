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
