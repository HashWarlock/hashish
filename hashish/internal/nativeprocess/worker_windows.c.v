module nativeprocess

import os

// The pinned V os.Process terminates the host on CreateProcess failure and
// leaves both read handles open. Own the Win32 handles for this one exchange.
#include <windows.h>

@[typedef]
struct C.STARTUPINFOEXW {
mut:
	StartupInfo     C.STARTUPINFOW
	lpAttributeList voidptr
}

@[typedef]
struct C.STARTUPINFOW {
mut:
	cb         u32
	dwFlags    u32
	hStdInput  voidptr
	hStdOutput voidptr
	hStdError  voidptr
}

@[typedef]
struct C.PROCESS_INFORMATION {
	hProcess voidptr
	hThread  voidptr
}

@[typedef]
struct C.SECURITY_ATTRIBUTES {
mut:
	nLength        u32
	bInheritHandle int
}

fn C.InitializeProcThreadAttributeList(voidptr, u32, u32, &uint) bool
fn C.UpdateProcThreadAttribute(voidptr, u32, uint, voidptr, uint, voidptr, voidptr) bool
fn C.DeleteProcThreadAttributeList(voidptr)
fn C.CreateJobObjectW(voidptr, voidptr) voidptr
fn C.AssignProcessToJobObject(voidptr, voidptr) bool
fn C.TerminateJobObject(voidptr, u32) bool
fn C.TerminateProcess(voidptr, u32) bool
fn C.ResumeThread(voidptr) u32
fn C.PeekNamedPipe(voidptr, voidptr, i32, voidptr, voidptr, voidptr) bool

pub struct Worker {
mut:
	job         voidptr
	process     voidptr
	output      voidptr
	diagnostics voidptr
}

const failed = 'Worker launch failed'

pub fn launch(path string, input string) !Worker {
	return launch_input(path, input, '')!
}

// Preload at most 4 KiB into a fresh 64 KiB pipe. Only the read end can
// enter the job, and the writer is closed before CreateProcessW.
pub fn launch_private(path string, frame string) !Worker {
	if frame.len < 1 || frame.len > 4096 { return error(failed) }
	return launch_input(path, '', frame)!
}

fn launch_input(path string, input string, frame string) !Worker {
	exe := path.to_wide()
	cmd := ('"' + path + '"').to_wide()
	folder := os.dir(path).to_wide()
	stdin := input.to_wide()
	env := ('LC_ALL=C\x00SystemRoot=' + os.getenv('SystemRoot') + '\x00').to_wide()
	defer {
		unsafe {
			free(exe)
			free(cmd)
			free(folder)
			free(stdin)
			free(env)
		}
	}
	mut w := Worker{}
	mut ready := false
	mut handles := [3]voidptr{init: voidptr(0)}
	defer {
		for handle in handles {
			if !isnil(handle) && handle != C.INVALID_HANDLE_VALUE { C.CloseHandle(handle) }
		}
		if !ready { w.close() }
	}
	mut sa := C.SECURITY_ATTRIBUTES{}
	sa.nLength = sizeof(C.SECURITY_ATTRIBUTES)
	sa.bInheritHandle = 1
	if frame != '' {
		mut writer := voidptr(0)
		if !C.CreatePipe(&handles[0], &writer, &sa, 65536) { return error(failed) }
		mut count := u32(0)
		ok := C.WriteFile(writer, frame.str, u32(frame.len), voidptr(&count), unsafe { nil })
		C.CloseHandle(writer)
		if !ok || count != u32(frame.len) { return error(failed) }
	} else {
		handles[0] = C.CreateFileW(stdin, C.GENERIC_READ, C.FILE_SHARE_READ, &sa, C.OPEN_EXISTING, C.FILE_ATTRIBUTE_NORMAL, 0)
	}
	if handles[0] == C.INVALID_HANDLE_VALUE || !C.CreatePipe(&w.output, &handles[1], &sa, 65536)
		|| !C.CreatePipe(&w.diagnostics, &handles[2], &sa, 65536)
		|| !C.SetHandleInformation(w.output, C.HANDLE_FLAG_INHERIT, 0)
		|| !C.SetHandleInformation(w.diagnostics, C.HANDLE_FLAG_INHERIT, 0) {
		return error(failed)
	}
	w.job = C.CreateJobObjectW(0, 0)
	if isnil(w.job) { return error(failed) }
	w.start_in_job(handles, exe, cmd, env, folder, 0)!
	ready = true
	return w
}

// Both worker types launch suspended with an explicit stream allowlist.
// The caller owns the stream handles and job, including all failure paths.
fn (mut w Worker) start_in_job(handles [3]voidptr, exe &u16, cmd &u16, env &u16, folder &u16, extra u32) ! {
	// Explicitly whitelist only the three child stream ends.
	mut bytes := uint(0)
	C.InitializeProcThreadAttributeList(0, 1, 0, &bytes)
	if bytes == 0 { return error(failed) }
	list := []u8{len: int(bytes)}
	if !C.InitializeProcThreadAttributeList(list.data, 1, 0, &bytes) { return error(failed) }
	defer { C.DeleteProcThreadAttributeList(list.data) }
	if !C.UpdateProcThreadAttribute(list.data, 0, C.PROC_THREAD_ATTRIBUTE_HANDLE_LIST, &handles[0],
		3 * sizeof(voidptr), 0, 0) {
		return error(failed)
	}
	mut startup := C.STARTUPINFOEXW{}
	startup.lpAttributeList = list.data
	startup.StartupInfo.cb = sizeof(C.STARTUPINFOEXW)
	startup.StartupInfo.dwFlags = C.STARTF_USESTDHANDLES
	startup.StartupInfo.hStdInput = handles[0]
	startup.StartupInfo.hStdOutput = handles[1]
	startup.StartupInfo.hStdError = handles[2]
	mut process := C.PROCESS_INFORMATION{}
	flags := u32(C.EXTENDED_STARTUPINFO_PRESENT | C.CREATE_UNICODE_ENVIRONMENT | C.CREATE_SUSPENDED) | extra
	if !C.CreateProcessW(exe, cmd, 0, 0, true, flags, env, folder, &startup.StartupInfo, &process) {
		return error(failed)
	}
	w.process = process.hProcess
	defer { C.CloseHandle(process.hThread) }
	if !C.AssignProcessToJobObject(w.job, w.process) || C.ResumeThread(process.hThread) == 0xffffffff {
		C.TerminateProcess(w.process, 1)
		return error(failed)
	}
}

// Distinguish a live but idle pipe (-1) from EOF (0), even when the
// immediate worker has already exited and the job is still closing.
fn read_pipe(pipe voidptr, buffer voidptr) !int {
	mut available := C.DWORD(0)
	if !C.PeekNamedPipe(pipe, 0, 0, 0, &available, 0) {
		if C.GetLastError() == C.ERROR_BROKEN_PIPE { return 0 }
		return error('Worker pipe failed')
	}
	if available == 0 { return -1 }
	mut size := C.DWORD(0)
	if !C.ReadFile(pipe, buffer, C.DWORD(int_min(4096, int(available))), &size, 0) {
		return error('Worker read failed')
	}
	return int(size)
}

fn (mut w Worker) poll_streams() !(bool, string, int, bool) {
	state := C.WaitForSingleObject(w.process, 0)
	if state != C.WAIT_TIMEOUT && state != C.WAIT_OBJECT_0 { return error('Worker poll failed') }
	mut buffer := [4096]u8{}
	n := read_pipe(w.output, &buffer[0])!
	output := if n > 0 { buffer[..n].bytestr() } else { '' }
	// Never materialize diagnostic data as a string.
	count := read_pipe(w.diagnostics, &buffer[0])!
	return state == C.WAIT_TIMEOUT, output, int_max(0, count), n == 0 && count == 0
}

pub fn (mut w Worker) poll() !(bool, string, int) {
	alive, output, count, _ := w.poll_streams()!
	return alive, output, count
}

pub fn (mut w Worker) finish() int {
	mut code := C.DWORD(0)
	if !C.GetExitCodeProcess(w.process, &code) { return -1 }
	return int(code)
}

pub fn (mut w Worker) close() {
	if !isnil(w.job) {
		C.TerminateJobObject(w.job, 1)
		C.CloseHandle(w.job)
	}
	if !isnil(w.process) {
		C.WaitForSingleObject(w.process, 1000)
		C.CloseHandle(w.process)
	}
	if !isnil(w.output) { C.CloseHandle(w.output) }
	if !isnil(w.diagnostics) { C.CloseHandle(w.diagnostics) }
}
