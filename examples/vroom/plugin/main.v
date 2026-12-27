module main

import hashish
import os
import rand
import time

// This example uses an isolated product root and a synthetic identity.
// Pass the approved digest of the executable built from ./notes.
fn main() {
	if os.args.len != 2 {
		eprintln('Expected the approved sha256 digest of ext.notes')
		exit(1)
	}
	root := os.join_path(os.temp_dir(), 'vroom-notes-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	principal := 'sha256:' + '3'.repeat(64)
	room := 'd1a27917-c73d-4a65-adde-5152327e7987'
	spec := hashish.VroomPluginSpec{
		name:    'ext.notes'
		digest:  os.args[1]
		members: ['status', 'reason']
	}
	approved := hashish.vroom_plugin_binding(principal, 'billing', room, spec)!
	until := time.now().unix() + 60
	worker := hashish.start_vroom_plugin(root, principal, 'billing', room, spec,
		fn [principal, room, approved, until] (user string, product string, id string, plugin string,
			binding string, method string) i64 {
			if user == principal && product == 'billing' && id == room && plugin == 'ext.notes'
				&& binding == approved && method in ['', 'status', 'reason'] {
				return until
			}
			return 0
		})!
	defer { worker.close() }
	println('Billing  |  ' + worker.call('status', 'Billing')!)
	println(worker.call('reason', 'Billing')!)
	if _ := worker.call('approve', 'Billing') { panic('Unexpected approval') }
	println('Approval denied')
}
