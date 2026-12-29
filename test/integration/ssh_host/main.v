module main

import hashish
import os
import time

fn main() {
	if os.args.len != 5 { panic('Expected the isolated SSH host fixture') }
	tools := hashish.VroomSshTools{os.args[1], os.args[2]}
	target := hashish.VroomSshTarget{
		principal:         'sha256:' + 'a'.repeat(64)
		product:           'billing'
		room:              '00000000-0000-0000-0000-000000000001'
		machine:           'build'
		host:              '127.0.0.1'
		port:              os.args[4].int()
		user:              os.args[3]
		host_public_key:   os.get_raw_line().trim_space()
		client_public_key: os.get_raw_line().trim_space()
	}
	expiry := time.now().unix_milli() + 90000
	for i in 0 .. 3 {
		if os.get_raw_line().trim_space() != 'connect' { panic('invalid test step') }
		answer := hashish.connect_vroom_ssh(target, fn [expiry] (q hashish.VroomSshRequest) hashish.VroomSshGrant {
			assert q.machine == 'build' && q.host == '127.0.0.1'
			// The fixture's public keys came from the trusted test launcher.
			return hashish.VroomSshGrant{true, true, true, 1, expiry, q.host_fingerprint, q.client_fingerprint}
		}, tools) or {
			if i != 2 { panic('Expected the original host key') }
			assert err.msg() == 'Vroom SSH connection unavailable'
			println('refused')
			continue
		}
		println('verified ' + answer)
	}
}
