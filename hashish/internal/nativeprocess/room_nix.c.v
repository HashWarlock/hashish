module nativeprocess

import encoding.utf8
import os

#flag linux -D_GNU_SOURCE
#flag linux -ldl
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

// Keep V's builtin prototype (which uses V int for pid_t) out of cached
// module declarations. Use the platform's <spawn.h> declaration directly.
#define hashish_room_spawn posix_spawn

@[typedef]
struct C.posix_spawnattr_t {}

@[typedef]
struct C.posix_spawn_file_actions_t {}

@[typedef]
struct C.siginfo_t {
	si_pid i32
}

fn C.posix_spawnattr_init(&C.posix_spawnattr_t) i32
fn C.posix_spawnattr_destroy(&C.posix_spawnattr_t) i32
fn C.posix_spawnattr_setflags(&C.posix_spawnattr_t, i16) i32
fn C.posix_spawnattr_setpgroup(&C.posix_spawnattr_t, i32) i32
fn C.posix_spawn_file_actions_init(&C.posix_spawn_file_actions_t) i32
fn C.posix_spawn_file_actions_destroy(&C.posix_spawn_file_actions_t) i32
fn C.posix_spawn_file_actions_adddup2(&C.posix_spawn_file_actions_t, i32, i32) i32
fn C.posix_spawn_file_actions_addclose(&C.posix_spawn_file_actions_t, i32) i32
fn C.hashish_room_spawn(&i32, &char, voidptr, voidptr, &&char, &&char) i32
fn C.getpgrp() i32
fn C.waitid(i32, u32, &C.siginfo_t, i32) i32
fn C.waitpid(i32, &i32, i32) i32
fn C.WIFEXITED(i32) i32
fn C.WIFSIGNALED(i32) i32
fn C.WEXITSTATUS(i32) i32
fn C.pipe2(&i32, i32) i32
fn C.dlsym(voidptr, &char) voidptr

const room_launch_failed = 'Room worker launch failed'

fn room_group_leader() bool {
	return C.getpgrp() == C.getpid()
}

// One serialized owner. Keep the child PID reserved until group cleanup.
// Workers receive EOF only. LinkProcess can also write bounded frames.
@[noinit]
pub struct RoomProcess {
mut:
	pid         i32
	input       int = -1
	output      int = -1
	diagnostics int = -1
	code        int = -1
	killed      bool
	output_eof  bool
	signalled   bool
	in_room     bool
	guard_pid   i32
	guard_fd    int = -1
}

struct RoomPipe {
mut:
	read_fd  int
	write_fd int
}

fn (mut pipe RoomPipe) close() {
	if pipe.read_fd >= 0 { os.fd_close(pipe.read_fd) }
	if pipe.write_fd >= 0 { os.fd_close(pipe.write_fd) }
}

// All pipe ends are private across exec. Keep them above stderr even if
// the caller is a daemon without the three usual standard descriptors.
fn room_pipe() !RoomPipe {
	mut ends := [2]i32{}
	$if linux {
		if C.pipe2(&ends[0], C.O_CLOEXEC) != 0 { return error(room_launch_failed) }
	} $else {
		if C.pipe(&ends[0]) != 0 { return error(room_launch_failed) }
	}
	for i in 0 .. 2 {
		if ends[i] < 3 {
			moved := C.fcntl(ends[i], C.F_DUPFD_CLOEXEC, i32(3))
			if moved < 0 {
				C.close(ends[0])
				C.close(ends[1])
				return error(room_launch_failed)
			}
			C.close(ends[i])
			ends[i] = moved
		}
		$if !linux {
			if C.fcntl(ends[i], C.F_SETFD, i32(C.FD_CLOEXEC)) < 0 {
				C.close(ends[0])
				C.close(ends[1])
				return error(room_launch_failed)
			}
		}
	}
	return RoomPipe{ read_fd: ends[0], write_fd: ends[1] }
}

fn room_nonblocking(fd int) ! {
	flags := C.fcntl(i32(fd), C.F_GETFL)
	if flags < 0 || C.fcntl(i32(fd), C.F_SETFL, i32(flags | C.O_NONBLOCK)) != 0 {
		return error(room_launch_failed)
	}
}

type RoomCloseFrom = fn (&C.posix_spawn_file_actions_t, i32) i32

// Resolve the libc extension at runtime. This keeps the standalone CLI
// loadable on Linux distributions predating glibc 2.34.
fn room_closefrom() voidptr {
	return C.dlsym(voidptr(C.RTLD_DEFAULT), c'posix_spawn_file_actions_addclosefrom_np')
}

fn room_close_descriptors(actions &C.posix_spawn_file_actions_t, embedded bool) ! {
	symbol := room_closefrom()
	if !isnil(symbol) {
		// This action runs in the child *after* the three dup2 actions.
		// It also covers sockets accepted by a concurrent browser thread
		// between preparation of the actions and the actual spawn.
		close_from := RoomCloseFrom(symbol)
		if close_from(actions, 3) != 0 { return error(room_launch_failed) }
		return
	}
	// Only the standalone serial owner can use a descriptor snapshot.
	if embedded { return error(room_launch_failed) }
	descriptors := os.ls('/proc/self/fd') or { return error(room_launch_failed) }
	for name in descriptors {
		fd := name.i32()
		if fd < 3 { continue }
		state := C.fcntl(fd, C.F_GETFD)
		// The directory handle used by ls itself is closed by now.
		if state < 0 && C.errno == C.EBADF { continue }
		if state < 0 || (state & C.FD_CLOEXEC == 0
			&& C.posix_spawn_file_actions_addclose(actions, fd) != 0) {
			return error(room_launch_failed)
		}
	}
}

pub fn launch_map_room(args []string, env map[string]string) !&RoomProcess {
	return spawn_room(args, env, true)!
}

pub fn launch_room(args []string, env map[string]string) !&RoomProcess {
	return spawn_room(args, env, false)!
}

// Only re-execute this binary. No shell, PATH search or implicit environment.
fn spawn_room(args []string, env map[string]string, embedded bool) !&RoomProcess {
	return spawn_piped(os.executable(), args, env, embedded, '', false)!
}

type SpawnChdir = fn (&C.posix_spawn_file_actions_t, &char) i32

// Fill the anonymous pipe before spawn, with the reader still open. A
// nonblocking short write cannot expose a prefix or hang the launcher.
// There is never a temporary file, inherited secret or command argument.
pub fn launch_private(path string, frame string) !&RoomProcess {
	if frame.len < 1 || frame.len > 4096 { return error(room_launch_failed) }
	return spawn_piped(path, [], {'LC_ALL': 'C'}, true, frame, true)!
}

fn spawn_piped(exe string, args []string, env map[string]string, embedded bool,
	frame string, local_dir bool) !&RoomProcess {
	return spawn_piped_at(exe, args, env, embedded, frame, if local_dir { os.dir(exe) } else { '' })!
}

fn spawn_piped_at(exe string, args []string, env map[string]string, embedded bool,
	frame string, dir string) !&RoomProcess {
	return spawn_grouped_at(exe, args, env, embedded, frame, dir, 0)!
}

fn spawn_grouped_at(exe string, args []string, env map[string]string, embedded bool,
	frame string, dir string, group i32) !&RoomProcess {
	if !os.is_abs_path(exe) || exe.contains_u8(0) || group < 0 || group == 1
		|| (group != 0 && frame != '') { return error(room_launch_failed) }
	mut argv := []&char{cap: args.len + 2}
	argv << &char(exe.str)
	for arg in args {
		if arg.contains_u8(0) || !utf8.validate_str(arg) { return error(room_launch_failed) }
		argv << &char(arg.str)
	}
	argv << &char(unsafe { nil })
	mut envp := []&char{cap: env.len + 1}
	for key, value in env {
		if key == '' || key.contains_any('=\x00') || value.contains_u8(0)
			|| !utf8.validate_str(key) || !utf8.validate_str(value) {
			return error(room_launch_failed)
		}
		entry := key + '=' + value
		envp << &char(entry.str)
	}
	envp << &char(unsafe { nil })
	mut input := room_pipe()!
	defer { input.close() }
	mut output := room_pipe()!
	defer { output.close() }
	mut diagnostics := room_pipe()!
	defer { diagnostics.close() }
	room_nonblocking(output.read_fd)!
	room_nonblocking(diagnostics.read_fd)!
	room_nonblocking(input.write_fd)!
	mut actions := C.posix_spawn_file_actions_t{}
	if C.posix_spawn_file_actions_init(&actions) != 0 { return error(room_launch_failed) }
	defer { C.posix_spawn_file_actions_destroy(&actions) }
	for target, source in [input.read_fd, output.write_fd, diagnostics.write_fd] {
		if C.posix_spawn_file_actions_adddup2(&actions, i32(source), i32(target)) != 0 {
			return error(room_launch_failed)
		}
	}
	owner := room_owner.get() or { 0 }
	in_room := frame != '' && owner == os.getpid() && room_group_leader()
	if dir != '' {
		symbol := C.dlsym(voidptr(C.RTLD_DEFAULT), c'posix_spawn_file_actions_addchdir_np')
		if isnil(symbol) { return error(room_launch_failed) }
		chdir := SpawnChdir(symbol)
		if chdir(&actions, &char(dir.str)) != 0 { return error(room_launch_failed) }
	}
	if frame != '' {
		if C.write(i32(input.write_fd), frame.str, uint(frame.len)) != frame.len {
			return error(room_launch_failed)
		}
		os.fd_close(input.write_fd)
		input.write_fd = -1
	}
	mut attr := C.posix_spawnattr_t{}
	if C.posix_spawnattr_init(&attr) != 0 { return error(room_launch_failed) }
	defer { C.posix_spawnattr_destroy(&attr) }
	mut flags := if in_room { i16(0) } else { i16(C.POSIX_SPAWN_SETPGROUP) }
	$if macos {
		flags |= i16(C.POSIX_SPAWN_CLOEXEC_DEFAULT)
	} $else $if linux {
		room_close_descriptors(&actions, embedded)!
	} $else {
		if embedded { return error(room_launch_failed) }
	}
	if C.posix_spawnattr_setpgroup(&attr, group) != 0 || C.posix_spawnattr_setflags(&attr, flags) != 0 {
		return error(room_launch_failed)
	}
	mut pid := i32(0)
	if C.hashish_room_spawn(&pid, &char(exe.str), &actions, &attr, argv.data, envp.data) != 0 {
		return error(room_launch_failed)
	}
	child := &RoomProcess{ pid: pid, in_room: in_room, input: input.write_fd, output: output.read_fd, diagnostics: diagnostics.read_fd }
	input.write_fd = -1
	output.read_fd = -1
	diagnostics.read_fd = -1
	return child
}

pub fn (mut p RoomProcess) shutdown() {
	if p.input >= 0 {
		os.fd_close(p.input)
		p.input = -1
	}
}

pub fn (mut p RoomProcess) kill() {
	if p.pid > 1 && !p.killed {
		if p.guard_pid > 1 {
			p.stop_mcp_guard()
			// Keep direct ownership even if a program leaves its group.
			C.kill(p.pid, C.SIGKILL)
		} else if p.in_room {
			C.kill(p.pid, C.SIGKILL)
		} else {
			C.kill(-p.pid, C.SIGKILL)
		}
		p.killed = true
		p.shutdown()
	}
}

fn (mut p RoomProcess) reap() {
	defer { p.reap_mcp_guard() }
	if p.pid <= 1 { return }
	mut status := i32(0)
	for {
		res := C.waitpid(p.pid, &status, 0)
		if res < 0 && C.errno == C.EINTR { continue }
		if res == p.pid {
			p.signalled = C.WIFSIGNALED(status) != 0
			if C.WIFEXITED(status) != 0 { p.code = int(C.WEXITSTATUS(status)) }
		}
		p.pid = 0
		break
	}
	p.shutdown()
}

// WNOWAIT leaves the exited leader in place, so a recycled PID can never
// redirect the group signal at a different process.
fn (mut p RoomProcess) check_exit() ! {
	if p.pid <= 1 { return }
	mut info := C.siginfo_t{}
	if C.waitid(C.P_PID, u32(p.pid), &info, C.WEXITED | C.WNOHANG | C.WNOWAIT) != 0 {
		if C.errno == C.EINTR { return }
		if C.errno == C.ECHILD { p.pid = 0 }
		return error('Room worker wait failed')
	}
	if info.si_pid == p.pid {
		p.kill()
		p.reap()
	}
}

// Read each stream once per poll. Bytes on stderr are counted and never
// converted to text or copied to the output stream.
fn room_read(fd int, buffer &u8) !int {
	if fd < 0 { return 0 }
	count := C.read(i32(fd), buffer, 4096)
	if count >= 0 { return int(count) }
	if C.errno in [C.EAGAIN, C.EWOULDBLOCK, C.EINTR] { return -1 }
	return error('Room worker pipe failed')
}

pub fn (mut p RoomProcess) poll() !(bool, string, int) {
	if p.output < 0 { return error('Worker process closed') }
	if p.guard_pid > 1 && !p.killed {
		_, live := mcp_guard_status(p.guard_pid)
		if !live {
			p.kill()
			return error('Worker lifetime lost')
		}
	}
	p.check_exit()!
	mut buffer := [4096]u8{}
	out := room_read(p.output, &buffer[0])!
	p.output_eof = out == 0
	text := if out > 0 { buffer[..out].bytestr() } else { '' }
	errs := room_read(p.diagnostics, &buffer[0])!
	return p.pid > 1 || out != 0 || errs != 0, text, int_max(0, errs)
}

// Reading a closed pipe and observing the leader's exit are separate.
// The child may leave its diagnostics open after closing its control link.
pub fn (p &RoomProcess) control_closed() bool {
	return p.output_eof
}

pub fn (p &RoomProcess) observed_exit() bool {
	return p.pid <= 1
}

pub fn (p &RoomProcess) ended_by_signal() bool {
	return p.signalled
}

// Wait after an explicit kill. A normal owner first polls until both
// streams are drained, so finish cannot deadlock behind a full output pipe.
pub fn (mut p RoomProcess) finish() int {
	if p.killed {
		p.reap()
	} else {
		p.check_exit() or { return -1 }
	}
	return p.code
}

pub fn (mut p RoomProcess) close() {
	if p.in_room && p.pid > 1 {
		mut flag := interrupted
		flag.set(true)
	}
	p.kill()
	p.reap()
	p.shutdown()
	if p.output >= 0 { os.fd_close(p.output) }
	if p.diagnostics >= 0 { os.fd_close(p.diagnostics) }
	p.output = -1
	p.diagnostics = -1
}
