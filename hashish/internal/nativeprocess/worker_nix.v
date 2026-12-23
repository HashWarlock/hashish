module nativeprocess

import os
import sync

// Called after the application verifies the worker binding. An ambient
// environment variable alone never changes standalone timeout cleanup.
const room_owner = sync.new_once_lock[int]()

pub fn enter_room_group() ! {
	if !room_group_leader() { return error('Expected a private room process group') }
	mut owner := room_owner
	if !owner.set(os.getpid()) { return error('Room process group already claimed') }
}

// One managed room per process. A failed exchange may have left more
// than its direct child alive. After settling the claim the room must
// stop, allowing the supervisor to clean up the entire reserved group.
const interrupted = sync.new_once_lock[bool]()

pub fn room_interrupted() bool {
	return interrupted.get() or { false }
}

pub struct Worker {
mut:
	child    &os.Process
	finished bool
}

pub fn launch(path string, input string) !Worker {
	mut child := os.new_process(path)
	// Only a supervised group leader can contain extensions in its
	// own group. Standalone calls still get an isolated timeout group.
	owner := room_owner.get() or { 0 }
	child.use_pgroup = owner != os.getpid() || !room_group_leader()
	child.set_environment({
		'LC_ALL': 'C'
	})
	child.set_work_folder(os.dir(path))
	child.set_redirect_stdio()
	child.set_stdin_path(input)
	child.run()
	if child.pid <= 0 {
		child.close()
		return error('Worker launch failed')
	}
	return Worker{ child: child }
}

pub fn (mut w Worker) poll() !(bool, string, int) {
	alive := w.child.is_alive()
	return alive, w.child.stdout_read(), w.child.stderr_read().len
}

pub fn (mut w Worker) finish() int {
	w.child.wait()
	w.finished = true
	return w.child.code
}

pub fn (mut w Worker) close() {
	if !w.child.use_pgroup && !w.finished {
		mut flag := interrupted
		flag.set(true)
	}
	if w.child.is_alive() {
		if w.child.use_pgroup { w.child.signal_pgkill() }
		w.child.signal_kill()
		w.child.wait()
	}
	w.child.close()
}
