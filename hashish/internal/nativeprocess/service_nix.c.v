module nativeprocess

import encoding.utf8
import os

#include <fcntl.h>
#include <spawn.h>
#include <unistd.h>

fn C.posix_spawn_file_actions_addopen(&C.posix_spawn_file_actions_t, i32, &char, i32, u32) i32
fn C.setsid() i32

// The new CLI process calls this before taking the lifetime lock. No
// fork of a multithreaded V runtime, shell or inherited terminal.
pub fn detach_service() ! {
	if C.setsid() < 0 { return error(room_launch_failed) }
}

// Only the short-lived CLI calls this function. The child is reparented
// on its exit. The service has its own lifetime, unlike a worker group.
pub fn start_service(args []string, env map[string]string) ! {
	exe := os.executable()
	if !os.is_abs_path(exe) || exe.contains_u8(0) { return error(room_launch_failed) }
	mut argv := []&char{cap: args.len + 2}
	argv << &char(exe.str)
	for arg in args {
		if arg.contains_u8(0) || !utf8.validate_str(arg) { return error(room_launch_failed) }
		argv << &char(arg.str)
	}
	argv << &char(unsafe { nil })
	mut envp := []&char{cap: env.len + 1}
	for k, v in env {
		if k == '' || k.contains_any('=\x00') || v.contains_u8(0) || !utf8.validate_str(k) || !utf8.validate_str(v) {
			return error(room_launch_failed)
		}
		item := k + '=' + v
		envp << &char(item.str)
	}
	envp << &char(unsafe { nil })
	mut actions := C.posix_spawn_file_actions_t{}
	if C.posix_spawn_file_actions_init(&actions) != 0 { return error(room_launch_failed) }
	defer { C.posix_spawn_file_actions_destroy(&actions) }
	for fd in 0 .. 3 {
		mode := if fd == 0 { C.O_RDONLY } else { C.O_WRONLY }
		if C.posix_spawn_file_actions_addopen(&actions, i32(fd), c'/dev/null', mode, 0) != 0 {
			return error(room_launch_failed)
		}
	}
	mut attr := C.posix_spawnattr_t{}
	if C.posix_spawnattr_init(&attr) != 0 { return error(room_launch_failed) }
	defer { C.posix_spawnattr_destroy(&attr) }
	$if macos {
		if C.posix_spawnattr_setflags(&attr, i16(C.POSIX_SPAWN_CLOEXEC_DEFAULT)) != 0 {
			return error(room_launch_failed)
		}
	} $else $if linux {
		room_close_descriptors(&actions, false)!
	} $else {
		return error(room_launch_failed)
	}
	mut pid := i32(0)
	if C.hashish_room_spawn(&pid, &char(exe.str), &actions, &attr, argv.data, envp.data) != 0 {
		return error(room_launch_failed)
	}
}
