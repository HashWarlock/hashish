module chord

import os
import rand
import time

fn expect_worker_lock_busy(root string) ! {
	if mut duplicate := lock_worker(root, 'dispatch', 'room', 'agent', 'alice') {
		duplicate.release()
		return error('Duplicate worker acquired the same address')
	} else {
		if err.msg() != 'Worker lock unavailable' { return err }
	}
}

fn test_worker_lock_is_exclusive_but_scoped_and_contains_no_principal_or_product() ! {
	root := os.join_path(os.temp_dir(), 'worker-lock-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut first := lock_worker(root, 'dispatch', 'room', 'agent', 'alice')!
	defer { first.release() }
	expect_worker_lock_busy(root)!
	for address in [['dispatch', 'other', 'agent', 'alice'], ['dispatch', 'room', 'agent', 'bob'],
		['dispatch', 'room', 'other', 'alice'], ['billing', 'room', 'agent', 'alice']] {
		mut other := lock_worker(root, address[0], address[1], address[2], address[3])!
		other.release()
	}
	file := worker_lock_path('dispatch', 'room', 'agent', 'alice')!
	assert !file.contains('dispatch') && !file.contains('alice')
	assert os.is_file(os.join_path(root, file))
	first.release()
	mut next := lock_worker(root, 'dispatch', 'room', 'agent', 'alice')!
	next.release()
	if _ := worker_lock_path('', 'room', 'agent', 'alice') {
		assert false
	}
}

fn test_worker_lock_refuses_unsafe_paths_and_leaves_existing_data_intact() ! {
	root := os.join_path(os.temp_dir(), 'worker-lock-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(os.join_path(root, '.hashstack'), mode: 0o700)!
	file := os.join_path(root, worker_lock_path('dispatch', 'room', 'agent', 'alice')!)
	os.write_file(file, 'existing data')!
	if mut invalid := lock_worker(root, 'dispatch', 'room', 'agent', 'alice') {
		invalid.release()
		assert false
	}
	assert os.read_file(file)! == 'existing data'
	$if !windows {
		// Exercise the sidecar guard on a valid, independently openable
		// database. An unreadable main database could mask this failure.
		mut valid := lock_worker(root, 'dispatch', 'other', 'agent', 'alice')!
		valid.release()
		path := os.join_path(root, worker_lock_path('dispatch', 'other', 'agent', 'alice')!)
		os.symlink(file, path + '-wal')!
		if mut unsafe_lock := lock_worker(root, 'dispatch', 'other', 'agent', 'alice') {
			unsafe_lock.release()
			assert false, 'Accepted a symlink as a worker lock sidecar'
		} else {
			assert err.msg().starts_with('Symlink not allowed')
		}
		assert os.read_file(file)! == 'existing data'
	}
}

// Self-launch a disposable owner. Signal readiness only after BEGIN
// IMMEDIATE. The timeout bounds the child lifetime if its parent dies.
fn testsuite_begin() {
	if os.args.len != 2 || os.args[1] != '--chord-hold-worker-lock' { return }
	root := os.getwd()
	if !os.file_name(root).starts_with('worker-owner-') { exit(10) }
	mut owner := lock_worker(root, 'dispatch', 'room', 'agent', 'alice') or { exit(11) }
	os.write_file('acquired', '') or { exit(12) }
	time.sleep(30 * time.second)
	owner.release()
	exit(13)
}

fn test_worker_lock_recovers_after_owner_process_is_killed() ! {
	root := os.join_path(os.temp_dir(), 'worker-owner-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut child := os.new_process(os.executable())
	child.set_args(['--chord-hold-worker-lock'])
	child.set_work_folder(root)
	mut env := {
		'PATH': os.getenv('PATH')
	}
	$if windows {
		env['SystemRoot'] = os.getenv('SystemRoot')
	}
	child.set_environment(env)
	child.run()
	assert child.pid > 0 && child.pid != os.getpid()
	defer {
		if child.is_alive() { child.signal_kill() }
		child.wait()
		child.close()
	}
	ready := os.join_path(root, 'acquired')
	timer := time.new_stopwatch()
	for !os.exists(ready) {
		if !child.is_alive() { return error('Worker lock owner exited before readiness') }
		if timer.elapsed() > 15 * time.second { return error('Timed out waiting for owner') }
		time.sleep(5 * time.millisecond)
	}
	expect_worker_lock_busy(root)!
	assert child.is_alive()
	child.signal_kill()
	child.wait()
	// The child never calls release. Reuse the lock file in place.
	assert child.code > 0 && child.code != 13 && !child.is_alive()
	assert os.is_file(os.join_path(root, worker_lock_path('dispatch', 'room', 'agent', 'alice')!))
	mut successor := lock_worker(root, 'dispatch', 'room', 'agent', 'alice')!
	defer { successor.release() }
	expect_worker_lock_busy(root)!
}
