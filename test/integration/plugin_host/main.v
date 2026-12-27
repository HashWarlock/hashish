module main

import hashish
import json2
import os
import time

const room = '3b385249-9a25-411b-bd4d-2bfa341756bc'
const product = 'billing'

fn require(ok bool, what string) ! {
	if !ok { return error('Unexpected plugin ' + what) }
}

fn call(worker hashish.VroomPluginWorker, outcomes chan int) {
	value := worker.call('probe', 'wait') or {
		outcomes <- 0
		return
	}
	outcomes <- if value == 'private result' { 1 } else { 2 }
}

fn test_pending(worker hashish.VroomPluginWorker, revoke chan bool, mode string, directory string) ! {
	answers := chan int{cap: 1}
	spawn call(worker, answers)
	t := time.new_stopwatch()
	for !os.exists(os.join_path(directory, 'received')) {
		if t.elapsed() >= 8 * time.second || answers.len != 0 {
			return error('Missing worker receipt')
		}
		time.sleep(2 * time.millisecond)
	}
	if _ := worker.call('echo', 'concurrent') { return error('Overlapping call accepted') }
	if mode == 'close' {
		worker.close()
		worker.close()
	} else if mode != 'control' {
		revoke <- true
	}
	os.write_file(os.join_path(directory, 'resume'), '1')!
	select {
		response := <-answers {
			require(response == if mode == 'control' { 1 } else { 0 }, 'late reply')!
		}
		13 * time.second {
			return error('Worker lost pending reply')
		}
	}
}

fn run() ! {
	if os.args.len != 4 { return error('Expected scenario, executable digest and principal') }
	mode := os.args[1]
	principal := os.args[3]
	root := os.getwd()
	directory := os.getenv('HASHISH_EXTENSIONS_DIR')
	spec := hashish.VroomPluginSpec{
		name:       'ext.notes'
		digest:     os.args[2]
		members:    if mode == 'members' { ['echo'] } else { ['label', 'echo', 'probe'] }
		timeout_ms: if mode == 'stall' { 1500 } else { 10000 }
	}
	binding := hashish.vroom_plugin_binding(principal, product, room, spec)!
	revoke := chan bool{cap: 1}
	access := fn [principal, mode, binding, revoke] (who string, source string, id string, name string, key string, member string) i64 {
		if who != principal || source != product || id != room || name != 'ext.notes' || key != binding || mode == 'denied'
			|| member !in ['', 'echo', 'label', 'probe'] {
			return 0
		}
		if mode == 'member' && member == 'probe' { return 0 }
		if revoke.len != 0 && (mode == 'server' || member == 'probe') {
			return if mode == 'expired' { time.now().unix() } else { i64(0) }
		}
		return time.now().unix() + 120
	}
	worker := hashish.start_vroom_plugin(root, principal, product, room, spec, access) or {
		require(mode in ['denied', 'invalid', 'startup-error', 'members'] && err.msg() == 'Private Vroom plugin unavailable', 'startup refusal')!
		return
	}
	defer { worker.close() }
	require(mode !in ['denied', 'invalid', 'startup-error', 'members'], 'startup accepted')!
	match mode {
		'ready' {
			if other := hashish.start_vroom_plugin(root, principal, product, room, spec, access) {
				other.close()
				return error('Duplicate worker')
			}
			if _ := worker.call('unknown', 'hidden') { return error('Unknown method ran') }
			if _ := worker.call('echo', 'x'.repeat(2049)) { return error('Large request accepted') }
			if _ := worker.call('echo', '\t'.repeat(2048)) {
				return error('Oversized frame accepted')
			}
			require(worker.call('label', 'S1')! == 'S1 v1', 'label')!
			for value in ['hello', '', '🟡\nreview "Billing"', 'x'.repeat(2048)] {
				require(worker.call('echo', value)! == value, 'echo')!
			}
			alias_handle := worker
			worker.close()
			if _ := alias_handle.call('echo', 'retired') { return error('Stale handle') }
			next := hashish.start_vroom_plugin(root, principal, product, room, spec, access)!
			defer { next.close() }
			alias_handle.close()
			require(next.call('label', 'S2')! == 'S2 v1', 'reacquired address')!
		}
		'benchmark' {
			mut times := []i64{cap: 100}
			for i in 0 .. 110 {
				t := time.new_stopwatch()
				reply := worker.call('echo', 'release')!
				duration := t.elapsed().nanoseconds()
				require(reply == 'release' && duration > 0, 'timing')!
				if i >= 10 { times << duration }
			}
			println(json2.encode(times))
		}
		'control', 'server', 'tool', 'close', 'expired' {
			test_pending(worker, revoke, mode, directory)!
		}
		else {
			if _ := worker.call('probe', mode) {
				return error('Invalid call result')
			} else {
				require(err.msg() == 'Private Vroom plugin unavailable', 'private error')!
			}
		}
	}
	if mode !in ['ready', 'benchmark', 'control'] {
		if _ := worker.call('echo', 'replay') { return error('Reused stale worker') }
	}
	worker.close()
	worker.close()
}

fn main() {
	run() or {
		eprintln(err.msg())
		exit(1)
	}
	// Keep this host alive until the parent finishes its resource checks.
	println('Checked ' + os.args[1])
	flush_stdout()
	if os.get_raw_line().trim_space() != 'exit' { exit(2) }
}
