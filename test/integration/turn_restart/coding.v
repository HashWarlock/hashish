module main

import hashish
import json2
import os

// A real project, a held first upload and one queued input. The parent
// kills this process at successive points, then reopens the same store.
fn recover_coding() ! {
	root := os.args[1]
	fresh := os.args[2] == 'create'
	mount := os.join_path(root, 'machine')
	if fresh {
		os.mkdir_all(os.join_path(mount, 'ledger'))!
		os.write_file(os.join_path(mount, 'ledger', 'version.txt'), 'version 2')!
	}
	host := hashish.VroomCodingHost{
		selection: hashish.VroomMachineSelection{
			root:      mount
			machine:   'this-device'
			room:      '00000000-0000-0000-0000-000000000123'
			product:   'billing'
			principal: 'sha256:' + 'a'.repeat(64)
		}
		version:   1
		models:    ['review']
		authorize: fn (q hashish.VroomCodingCheck) hashish.VroomCodingGrant {
			return hashish.VroomCodingGrant{
				member:     q.product == 'billing' && q.address.project == 'billing-project'
				live:       true
				edit:       true
				make:       true
				approved:   true
				generation: 1
				expires_ms: 4102444800000
			}
		}
		machine:   fn (q hashish.VroomMachineRequest) hashish.VroomMachineGrant {
			return hashish.VroomMachineGrant{
				member:     true
				live:       true
				machine:    q.machine == 'this-device'
				work:       q.folder == 'ledger'
				approved:   q.action in ['describe', 'read', 'select']
				generation: 1
				expires_ms: 4102444800000
			}
		}
		generate:  fn (a hashish.VroomCodingAddress, input json2.Any) !json2.Any {
			msgs := input.as_map()['messages']!.as_array()
			if a.session != 'first' || a.defaults.model != 'review' || a.defaults.folder != 'ledger'
				|| msgs[0].as_map()['content']!.str() != 'Review release'
				|| input.as_map()['uploads']!.as_array().len != 1 {
				return error('Scope changed')
			}
			if msgs.len == 1 {
				mark('generate')
				return {
					'calls': json2.Any([json2.Any({
						'id':        json2.Any('file')
						'name':      'read'
						'arguments': {
							'path': json2.Any('version.txt')
						}
					})])
				}
			}
			if !json2.encode(msgs[2]).contains('version 2') { return error('Wrong file') }
			if msgs.len == 3 {
				mark('answer')
				return {
					'answer': json2.Any('Ready')
				}
			}
			if msgs.len != 5 || msgs[4].as_map()['content']!.str() != 'Confirm' {
				return error('Wrong order')
			}
			mark('follow')
			return {
				'answer': json2.Any('Confirmed')
			}
		}
	}
	p := if fresh {
		hashish.create_vroom_project(root, 'billing-project', host, hashish.VroomCodingCreate{
			name:   'Billing'
			folder: 'ledger'
		})!
	} else {
		hashish.open_vroom_project(root, 'billing-project', host)!
	}
	defer { p.close() }
	if fresh { mark('created') }
	data := 'Release 2'.bytes()
	first := hashish.VroomCodingStart{
		project:  'billing-project'
		revision: 1
		prompt:   'Review release'
		files:    [hashish.vroom_coding_attachment('release.txt', data)]
	}
	mut row := p.view('first') or {
		handed := p.start('first', first)!
		mark('handed')
		handed
	}
	if row.count == 1 {
		row = p.send('second', 'first', 'Confirm')!
		mark('queued')
	}
	if row.files[0].status == 'pending' {
		row = p.upload_failed('failed', 'first', 'release.txt')!
		mark('failed')
	}
	if row.files[0].status == 'failed' {
		row = p.upload('put', 'first', 'release.txt', data)!
		mark('landed')
	}
	if !row.placed {
		row = p.resume('resubmit', 'first')!
		mark('admitted')
	}
	for _ in 0 .. 4 {
		if row.phase == 'idle' { break }
		row = p.step('first')!
		if row.phase == 'tools' { mark('tools') }
	}
	if p.start('first', first)!.count != 2 || p.file('first', 'release.txt')! != data
		|| p.answer('first', 'first')! != 'Ready' || p.answer('first', 'second')! != 'Confirmed' {
		return error('Wrong recovery')
	}
	if fresh { mark('idle') }
	println('complete')
}
