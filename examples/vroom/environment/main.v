module main

import hashish
import os
import rand
import time

// A self-contained example. Only the installed executable and fixed argv
// can be selected. No provider, server, shell, PATH or credential is needed.
struct Access {
mut:
	work bool = true
}

fn main() {
	run_example() or { panic(err) }
}

fn run_example() ! {
	if os.args.len == 2 && os.args[1] == '--check-inventory' {
		value := os.read_file('release.txt') or { exit(3) }
		if value != 'ready' { exit(4) }
		println('Inventory is ready for release.')
		return
	}
	if os.args.len != 1 { exit(2) }
	root := os.join_path(os.temp_dir(), 'vroom-example-' + rand.uuid_v4())
	folder := os.join_path(root, 'inventory')
	os.mkdir_all(folder, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(folder, 'release.txt'), 'ready')!
	mut access := &Access{}
	selection := hashish.VroomMachineSelection{
		principal: 'sha256:' + 'b'.repeat(64)
		product:   'inventory'
		room:      '00000000-0000-0000-0000-000000000001'
		machine:   'this-device'
		root:      root
		folder:    'inventory'
		programs:  {
			'release-check': os.executable()
		}
	}
	env := hashish.select_vroom_machine(selection, fn [mut access, selection] (request hashish.VroomMachineRequest) hashish.VroomMachineGrant {
		approved := request.action in ['select', 'describe']
			|| (request.action == 'exec' && request.program == 'release-check' && !request.shell
				&& request.args == ['--check-inventory'] && request.path == '.')
		return hashish.VroomMachineGrant{
			member:     request.principal == selection.principal && request.product == selection.product
				&& request.room == selection.room
			live:       true
			machine:    request.machine == selection.machine && request.folder == selection.folder
			work:       access.work
			approved:   approved
			generation: 1
			expires_ms: time.now().unix_milli() + 60000
		}
	})!
	println(env.prompt())
	command := hashish.VroomEnvironmentCommand{ program: 'release-check', args: ['--check-inventory'] }
	mut process := env.start(command)!
	defer { process.close() }
	for {
		packet := process.poll(false)!
		print(packet.stdout)
		if !packet.running {
			if packet.exit_code != 0 { return error('Release check failed') }
			break
		}
		time.sleep(time.millisecond)
	}
	access.work = false
	println(env.prompt())
	if _ := env.start(command) {
		return error('Unexpected approval')
	} else {
		if err.msg() != 'environment_lost' { return err }
		println('Work permission withdrawn. Launch refused.')
	}
}
