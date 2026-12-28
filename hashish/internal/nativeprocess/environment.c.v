module nativeprocess

import os

// Only approved machine commands may expose stderr. Keep this capability
// separate from RoomProcess.poll, which counts diagnostics without copying.
@[noinit]
pub struct EnvironmentProcess {
mut:
	child &RoomProcess
}

pub fn launch_environment(path string, args []string, env map[string]string, cwd string) !&EnvironmentProcess {
	if !os.is_abs_path(path) || !os.is_abs_path(cwd) || path.contains_u8(0) || cwd.contains_u8(0) {
		return error('spawn_error')
	}
	$if windows {
		folder := cwd.to_wide()
		defer { unsafe { free(folder) } }
		mut block := env.clone()
		block['SystemRoot'] = os.getenv('SystemRoot')
		mut child := launch_windows_room(path, args, block, folder)!
		child.shutdown()
		return &EnvironmentProcess{child}
	} $else {
		mut child := spawn_piped_at(path, args, env, true, '', cwd)!
		child.shutdown()
		return &EnvironmentProcess{child}
	}
}

pub fn (mut proc EnvironmentProcess) poll() !(bool, string, string) {
	mut p := proc.child
	mut buf := [4096]u8{}
	$if windows {
		if p.closed { return error('invalid') }
		state := C.WaitForSingleObject(p.child.process, 0)
		if state != C.WAIT_TIMEOUT && state != C.WAIT_OBJECT_0 { return error('unknown') }
		if state == C.WAIT_OBJECT_0 { p.release_job() }
		n := read_pipe(p.child.output, &buf[0])!
		stdout := if n > 0 { buf[..n].bytestr() } else { '' }
		m := read_pipe(p.child.diagnostics, &buf[0])!
		stderr := if m > 0 { buf[..m].bytestr() } else { '' }
		return state == C.WAIT_TIMEOUT || n != 0 || m != 0, stdout, stderr
	} $else {
		if p.output < 0 { return error('invalid') }
		p.check_exit()!
		n := room_read(p.output, &buf[0])!
		stdout := if n > 0 { buf[..n].bytestr() } else { '' }
		m := room_read(p.diagnostics, &buf[0])!
		stderr := if m > 0 { buf[..m].bytestr() } else { '' }
		return p.pid > 1 || n != 0 || m != 0, stdout, stderr
	}
}

pub fn (mut proc EnvironmentProcess) finish() int {
	return proc.child.finish()
}

pub fn (mut proc EnvironmentProcess) close() {
	proc.child.close()
}
