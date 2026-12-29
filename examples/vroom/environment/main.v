module main

import hashish
import os
import rand
import time

// Only one absolute program and one exact argument are approved.
// The child needs no shell, inherited PATH or application DLLs.
struct Access {
mut:
	work bool = true
}

fn main() {
	if os.args.len != 1 { exit(2) }
	run_example() or { panic(err) }
}

fn release_program() !string {
	// On Windows, starting another copy of the host in an empty
	// environment can lose the runtime SQLite DLL supplied by UCRT64.
	$if windows {
		root := os.getenv('SystemRoot')
		if !os.is_abs_path(root) { return error('Missing Windows system directory') }
		return os.join_path(root, 'System32', 'sort.exe')
	} $else {
		return if os.is_file('/usr/bin/sort') { '/usr/bin/sort' } else { '/bin/sort' }
	}
}

fn release_ready(status int, output string) bool {
	return status == 0 && output.replace('\r\n', '\n') == 'quality ready\nsecurity ready\n'
}

fn run_example() ! {
	root := os.join_path(os.temp_dir(), 'vroom-example-' + rand.uuid_v4())
	folder := os.join_path(root, 'inventory')
	os.mkdir_all(folder, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	os.write_file(os.join_path(folder, 'release.txt'), 'security ready\r\nquality ready\r\n')!
	program := release_program()!
	mut access := &Access{}
	selection := hashish.VroomMachineSelection{
		principal: 'sha256:' + 'b'.repeat(64)
		product:   'inventory'
		room:      '00000000-0000-0000-0000-000000000001'
		machine:   'this-device'
		root:      root
		folder:    'inventory'
		programs:  {
			'release-check': program
		}
	}
	env := hashish.select_vroom_machine(selection, fn [mut access, selection] (request hashish.VroomMachineRequest) hashish.VroomMachineGrant {
		approved := request.action in ['select', 'describe']
			|| (request.action == 'exec' && request.program == 'release-check' && !request.shell
				&& request.args == ['release.txt'] && request.path == '.')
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
	command := hashish.VroomEnvironmentCommand{ program: 'release-check', args: ['release.txt'] }
	mut process := env.start(command)!
	defer { process.close() }
	mut output := ''
	for {
		packet := process.poll(false)!
		output += packet.stdout
		if !packet.running {
			if !release_ready(packet.exit_code, output) {
				return error('Release check failed (exit ${packet.exit_code})')
			}
			println('Inventory is ready for release.')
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
