module main

import hashish
import os
import rand
import time

struct DemoGrant {
mut:
	work bool = true
}

// No live profiles or credentials. The host writes a synthetic display
// preference. Vroom reads it through the selected machine on each change.
fn main() {
	run_demo() or { panic(err) }
}

fn run_demo() ! {
	root := os.join_path(os.temp_dir(), 'vroom-settings-' + rand.uuid_v4())
	os.mkdir_all(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	file := os.join_path(root, 'view.txt')
	os.write_file(file, 'plan')!
	mut grant := &DemoGrant{}
	selection := hashish.VroomMachineSelection{
		principal: 'sha256:' + 'a'.repeat(64)
		product: 'dispatch'
		room: '00000000-0000-0000-0000-000000000021'
		machine: 'this-device'
		root: root
	}
	machine := hashish.select_vroom_machine(selection, fn [grant, selection] (req hashish.VroomMachineRequest) hashish.VroomMachineGrant {
		return hashish.VroomMachineGrant{
			member: req.product == selection.product && req.principal == selection.principal
				&& req.room == selection.room
			machine: req.machine == selection.machine && req.folder == '.'
			live: true
			work: grant.work
			approved: req.action == 'select'
				|| (req.action == 'settings' && req.target == 'dispatch.review' && req.args == ['ROOM_VIEW'])
				|| (req.action == 'watch' && req.path in ['.', 'view.txt'])
				|| (req.action == 'read' && req.path == 'view.txt')
			expires_ms: time.now().unix_milli() + 60000
			generation: 1
		}
	})!
	mut monitor := machine.watch_settings(fn [machine] (names []string) !hashish.VroomLoginRead {
		if names != ['ROOM_VIEW'] { return error('Unexpected setting') }
		value := machine.project_text('view.txt')!
		if value !in ['plan', 'review'] { return error('Unknown view') }
		return hashish.VroomLoginRead{
			kind: 'shell'
			files: ['view.txt']
			values: {'ROOM_VIEW': value}
		}
	})
	defer { monitor.close() }
	monitor.register('dispatch.review', ['ROOM_VIEW'])!
	first := monitor.wait(0)!
	if first.len != 2 || monitor.resolve(first.last())!.text != 'plan' {
		return error('Initial view unavailable')
	}
	println('Dispatch opened the planning view.')
	monitor.wait(0)! // Verify the newly discovered file before the next edit.
	os.write_file(file, 'review')!
	timer := time.new_stopwatch()
	for timer.elapsed() < 5 * time.second {
		for notice in monitor.wait(750)! {
			if notice.kind != 'changed' { continue }
			if monitor.resolve(notice)!.text != 'review' { return error('Stale view') }
			println('The dashboard switched to release review.')
			grant.work = false
			if _ := monitor.resolve(notice) { return error('Unexpected access') }
			println('Work access withdrawn. The saved notice is no longer valid.')
			return
		}
	}
	return error('Timed out waiting for the view to change')
}
