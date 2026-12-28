module main

// A private release review with an in-memory provider. Only the selected
// inventory folder and its single version file are approved for reading.
import hashish
import json2
import os
import rand
import time

fn provider(a hashish.VroomCodingAddress, input json2.Any) !json2.Any {
	if a.defaults.model != 'review' || a.session != 'check' || a.defaults.folder != 'inventory' {
		return error('Unexpected coding session')
	}
	messages := input.as_map()['messages']!.as_array()
	if messages.len == 1 {
		return {
			'calls': json2.Any([json2.Any({
				'id':        json2.Any('check-release')
				'name':      'read'
				'arguments': {
					'path': json2.Any('version.txt')
				}
			})])
		}
	}
	if messages.len == 3 && json2.encode(messages[2]).contains('2.4.0') {
		return {
			'answer': json2.Any('Inventory is ready for version 2.4.0.')
		}
	}
	return error('Release check failed')
}

fn main() {
	run_example() or { panic(err) }
}

fn run_example() ! {
	root := os.join_path(os.temp_dir(), 'vroom-coding-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mount := os.join_path(root, 'machine')
	os.mkdir_all(os.join_path(mount, 'inventory'))!
	os.write_file(os.join_path(mount, 'inventory', 'version.txt'), '2.4.0')!
	machine := hashish.VroomMachineSelection{
		principal: 'sha256:' + 'b'.repeat(64)
		product:   'billing'
		room:      '00000000-0000-0000-0000-000000000001'
		machine:   'this-device'
		root:      mount
	}
	until := time.now().unix_milli() + 60000
	host := hashish.VroomCodingHost{
		selection: machine
		models:    ['review']
		version:   1
		authorize: fn [machine, until] (q hashish.VroomCodingCheck) hashish.VroomCodingGrant {
			permit := q.action in ['open', 'create', 'start', 'view', 'send', 'upload', 'step',
				'answer']
				|| (q.action == 'model' && q.target == 'review')
				|| (q.action == 'read' && q.target == 'version.txt')
				|| (q.action == 'read_upload' && q.target == 'plan.txt')
				|| (q.action == 'tool' && q.target in ['read', 'read_upload'])
			return hashish.VroomCodingGrant{
				member:     q.principal == machine.principal && q.product == machine.product && q.room == machine.room
				live:       true
				approved:   permit && q.address.project == 'release'
				make:       true
				edit:       true
				generation: 1
				expires_ms: until
			}
		}
		machine:   fn [machine, until] (q hashish.VroomMachineRequest) hashish.VroomMachineGrant {
			return hashish.VroomMachineGrant{
				member:     q.principal == machine.principal && q.product == machine.product && q.room == machine.room
				live:       true
				machine:    q.machine == machine.machine
				work:       q.folder == 'inventory'
				approved:   q.action in ['select', 'describe'] || (q.action == 'read' && q.path == 'version.txt')
				generation: 1
				expires_ms: until
			}
		}
		generate:  provider
	}
	p := hashish.create_vroom_project(root, 'release', host, hashish.VroomCodingCreate{
		name:   'Release review'
		folder: 'inventory'
	})!
	data := 'Confirm the inventory version.'.bytes()
	draft := hashish.VroomCodingStart{
		project:  'release'
		revision: 1
		prompt:   'Check the inventory release.'
		files:    [hashish.vroom_coding_attachment('plan.txt', data)]
	}
	row := p.start('check', draft)!
	println('Billing  |  Review opened in ' + row.address.defaults.folder + '.')
	if row.phase != 'uploading' { return error('Expected a pending file') }
	p.close()

	resumed := hashish.open_vroom_project(root, 'release', host)!
	defer { resumed.close() }
	resumed.upload('upload', 'check', 'plan.txt', data)!
	println('Review   |  Plan attached after restart.')
	for _ in 0 .. 3 { resumed.step('check')! }
	if resumed.start('check', draft)!.count != 1 { return error('Repeated request') }
	println('Review   |  ' + resumed.answer('check', 'check')!)
}
