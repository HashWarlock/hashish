module nativeprocess

import os

pub struct Worker {
mut:
	child &os.Process
}

pub fn launch(path string, input string) !Worker {
	mut child := os.new_process(path)
	child.use_pgroup = true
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
	return Worker{child}
}

pub fn (mut w Worker) poll() !(bool, string, int) {
	alive := w.child.is_alive()
	return alive, w.child.stdout_read(), w.child.stderr_read().len
}

pub fn (mut w Worker) finish() int {
	w.child.wait()
	return w.child.code
}

pub fn (mut w Worker) close() {
	if w.child.is_alive() {
		w.child.signal_pgkill()
		w.child.signal_kill()
		w.child.wait()
	}
	w.child.close()
}
