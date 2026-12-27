module nativeprocess

import encoding.utf8
import os
import strings

#include <windows.h>

@[typedef]
struct C.JOBOBJECT_BASIC_LIMIT_INFORMATION {
mut:
	LimitFlags u32
}

@[typedef]
struct C.JOBOBJECT_EXTENDED_LIMIT_INFORMATION {
mut:
	BasicLimitInformation C.JOBOBJECT_BASIC_LIMIT_INFORMATION
}

fn C.SetInformationJobObject(voidptr, i32, voidptr, u32) bool
fn C.CompareStringOrdinal(&u16, i32, &u16, i32, int) i32

// All arguments are literal CRT argv entries. For every run of backslashes
// double those before a quote (including the closing quote) and escape any
// embedded quote. CreateProcessW receives the executable separately.
fn room_command(executable string, args []string) !string {
	mut command := strings.new_builder(256)
	command.write_string('"' + executable + '"')
	for arg in args {
		if arg.contains_u8(0) || !utf8.validate_str(arg) { return error(failed) }
		command.write_string(' "')
		mut slashes := 0
		for ch in arg {
			if ch == `\\` {
				slashes++
				continue
			}
			count := if ch == `"` { slashes * 2 + 1 } else { slashes }
			for _ in 0 .. count { command.write_u8(`\\`) }
			slashes = 0
			command.write_u8(ch)
		}
		for _ in 0 .. slashes * 2 { command.write_u8(`\\`) }
		command.write_u8(`"`)
	}
	return command.str()
}

struct RoomEnvKey {
	name string
	wide &u16
}

fn compare_room_keys(a &RoomEnvKey, b &RoomEnvKey) int {
	// CompareStringOrdinal returns 1, 2, 3 for less, equal, greater.
	return int(C.CompareStringOrdinal(a.wide, -1, b.wide, -1, 1)) - 2
}

// Windows environment names are case insensitive. Reject aliases, preserve
// the supplied spelling and send a double NUL even for an empty environment.
fn room_environment(env map[string]string) !string {
	mut keys := []RoomEnvKey{cap: env.len}
	defer {
		for key in keys {
			unsafe { free(key.wide) }
		}
	}
	for key, value in env {
		if key == '' || key.contains('=') || key.contains_u8(0) || value.contains_u8(0)
			|| !utf8.validate_str(key) || !utf8.validate_str(value) {
			return error(failed)
		}
		keys << RoomEnvKey{key, key.to_wide()}
	}
	keys.sort_with_compare(compare_room_keys)
	mut block := strings.new_builder(256)
	for i, key in keys {
		if i > 0 {
			previous := keys[i - 1]
			if compare_room_keys(&previous, &key) != -1 { return error(failed) }
		}
		block.write_string(key.name)
		block.write_u8(`=`)
		block.write_string(env[key.name])
		block.write_u8(0)
	}
	if keys.len == 0 { block.write_u8(0) }
	// to_wide adds the final terminator while preserving interior NULs.
	return block.str()
}

@[noinit]
pub struct RoomProcess {
mut:
	child    Worker
	input    voidptr
	killed   bool
	finished bool
	closed   bool
	code     int = -1
}

// Both owners use the explicit PROC_THREAD_ATTRIBUTE_HANDLE_LIST below.
pub fn launch_map_room(args []string, env map[string]string) !&RoomProcess {
	return launch_room(args, env)!
}

// launch_room starts only this executable. No command shell, PATH lookup,
// process-global environment edits or inheritable parent control handles.
pub fn launch_room(args []string, env map[string]string) !&RoomProcess {
	return launch_windows_room(os.executable(), args, env, unsafe { nil })!
}

// An already verified image runs in its install directory with the same
// explicit handle list, private job and no inherited parent environment.
pub fn launch_pinned(path string) !&RoomProcess {
	folder := os.dir(path).to_wide()
	defer { unsafe { free(folder) } }
	return launch_windows_room(path, [], {'LC_ALL': 'C', 'SystemRoot': os.getenv('SystemRoot')}, folder)!
}

fn launch_windows_room(path string, args []string, env map[string]string, folder &u16) !&RoomProcess {
	// A truncated GetModuleFileNameW result can include its terminating
	// NUL in the reported length. Never execute a prefix of the path.
	if !os.is_abs_path(path) || path.contains_u8(0) || path.contains('"') { return error(failed) }
	command := room_command(path, args)!
	environment := room_environment(env)!
	exe := path.to_wide()
	cmd := command.to_wide()
	block := environment.to_wide()
	defer {
		unsafe {
			free(exe)
			free(cmd)
			free(block)
		}
	}
	mut p := &RoomProcess{}
	mut ready := false
	mut handles := [3]voidptr{init: voidptr(0)}
	defer {
		for handle in handles {
			if !isnil(handle) { C.CloseHandle(handle) }
		}
		if !ready {
			p.shutdown()
			p.child.close()
		}
	}
	// Create non-inheritable from the outset. Only the child's pipe ends
	// ever become inheritable, and only those three enter the allowlist.
	if !C.CreatePipe(&handles[0], &p.input, 0, 65536)
		|| !C.CreatePipe(&p.child.output, &handles[1], 0, 65536)
		|| !C.CreatePipe(&p.child.diagnostics, &handles[2], 0, 65536) {
		return error(failed)
	}
	for handle in handles {
		if !C.SetHandleInformation(handle, C.HANDLE_FLAG_INHERIT, C.HANDLE_FLAG_INHERIT) {
			return error(failed)
		}
	}
	p.child.job = C.CreateJobObjectW(0, 0)
	if isnil(p.child.job) { return error(failed) }
	// Use the SDK layout and size, including the native pointer-width fields.
	mut limits := C.JOBOBJECT_EXTENDED_LIMIT_INFORMATION{}
	limits.BasicLimitInformation.LimitFlags = C.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
	if !C.SetInformationJobObject(p.child.job, C.JobObjectExtendedLimitInformation, &limits,
		sizeof(C.JOBOBJECT_EXTENDED_LIMIT_INFORMATION)) {
		return error(failed)
	}
	p.child.start_in_job(handles, exe, cmd, block, folder, C.CREATE_NO_WINDOW)!
	ready = true
	return p
}

// poll drains at most 4096 bytes per stream, exposing only the stderr count.
// A signalled process can still have several chunks buffered in its pipes.
pub fn (mut p RoomProcess) poll() !(bool, string, int) {
	if p.closed { return error('Worker process closed') }
	alive, output, count, drained := p.child.poll_streams()!
	if !alive {
		// No descendant may retain a stream after the direct worker exits.
		p.release_job()
		p.shutdown()
	}
	return alive || !drained, output, count
}

pub fn (mut p RoomProcess) shutdown() {
	if !isnil(p.input) {
		C.CloseHandle(p.input)
		p.input = voidptr(0)
	}
}

fn (mut p RoomProcess) release_job() {
	if !isnil(p.child.job) {
		C.CloseHandle(p.child.job)
		p.child.job = voidptr(0)
	}
}

pub fn (mut p RoomProcess) kill() {
	if p.closed || p.finished || p.killed { return }
	p.killed = true
	if !isnil(p.child.job) {
		C.TerminateJobObject(p.child.job, 1)
		p.release_job()
	}
	p.shutdown()
}

// A live child must first be drained or killed. After a kill wait for the
// asynchronous termination, then read the exit status of the signalled process.
pub fn (mut p RoomProcess) finish() int {
	if p.finished || p.closed { return p.code }
	timeout := if p.killed { i32(-1) } else { i32(0) }
	if C.WaitForSingleObject(p.child.process, timeout) != C.WAIT_OBJECT_0 { return -1 }
	p.code = p.child.finish()
	p.finished = true
	p.release_job()
	p.shutdown()
	return p.code
}

pub fn (mut p RoomProcess) close() {
	if p.closed { return }
	p.kill()
	p.finish()
	p.child.close()
	p.closed = true
}
