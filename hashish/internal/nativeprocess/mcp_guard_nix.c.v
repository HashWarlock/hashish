module nativeprocess

// Pi's file-server lifetime guarantee (MIT, docs/vroom/PI-LICENSE).
// The supervisor starts before the peer, in a new process group. Only
// the owning process has a writer for its lifetime pipe. In particular,
// the server and other concurrent launches do not inherit the writer.
import hashish.internal.contracts
import os
import time

#include <sys/stat.h>
#include <sys/wait.h>
#include <errno.h>
#include <signal.h>
#include <unistd.h>

const mcp_guard_arg = '--hashish-private-mcp-guard'

fn mcp_guard_pipe(fd i32) bool {
	mut st := C.stat{}
	return C.fstat(fd, &st) == 0 && u32(st.st_mode) & u32(C.S_IFMT) == u32(C.S_IFIFO)
}

// The private role must also work for V applications embedding the
// library without a CLI dispatcher. It never opens a product or peer.
fn init() {
	if os.args.len != 2 || os.args[1] != mcp_guard_arg || os.getenv('HASHISH_MCP_GUARD') != '1' {
		return
	}
	pid := C.getpid()
	reader := mcp_guard_pipe(0)
	writer := mcp_guard_pipe(1)
	if !reader || !writer || !room_group_leader() { exit(1) }
	mut packet := [2]u8{}
	for i in 0 .. 2 {
		for {
			n := C.read(0, &packet[i], 1)
			if n < 0 && C.errno == C.EINTR { continue }
			if n != 1 { exit(1) }
			break
		}
	}
	handshake := packet[0] == 71 && packet[1] == 10
	armed := contracts.mcp_guard_owner(pid, C.getpgrp(), reader, writer, handshake)
		&& C.write(1, c'+', 1) == 1
	if !armed { exit(1) }
	mut byte := u8(0)
	for {
		size := C.read(0, &byte, 1)
		interrupted_read := size < 0 && C.errno == C.EINTR
		match contracts.mcp_guard_disconnect(armed, C.getpgrp() == pid, int(size), interrupted_read) {
			1 { continue }
			2 {
				// Always our own private group. No PID comes from a message.
				C.kill(0, C.SIGKILL)
			}
			else {}
		}
		exit(1)
	}
}

// WNOWAIT retains the child's ID until the owner has stopped the group.
fn mcp_guard_status(pid i32) (bool, bool) {
	if pid <= 1 { return false, false }
	for {
		mut info := C.siginfo_t{}
		if C.waitid(C.P_PID, u32(pid), &info, C.WEXITED | C.WNOHANG | C.WNOWAIT) == 0 {
			return true, info.si_pid == 0
		}
		if C.errno != C.EINTR { return false, false }
	}
	return false, false
}

fn (mut p RoomProcess) stop_mcp_guard() {
	if p.guard_pid <= 1 { return }
	reserved, _ := mcp_guard_status(p.guard_pid)
	if contracts.mcp_guard_signal(p.guard_pid, reserved) {
		C.kill(-p.guard_pid, C.SIGKILL)
	}
	if p.guard_fd >= 0 { os.fd_close(p.guard_fd) }
	p.guard_fd = -1
}

fn (mut p RoomProcess) reap_mcp_guard() {
	if p.guard_pid <= 1 { return }
	if p.guard_fd >= 0 { p.stop_mcp_guard() }
	mut status := i32(0)
	for {
		if C.waitpid(p.guard_pid, &status, 0) >= 0 || C.errno != C.EINTR { break }
	}
	p.guard_pid = 0
}

fn await_mcp_guard(mut guard RoomProcess) ! {
	timer := time.new_stopwatch()
	if !guard.send_frame('G\n') { return error(room_launch_failed) }
	for {
		live, text, errors := guard.poll()!
		valid := errors == 0 && !guard.control_closed() && text in ['', '+']
		match contracts.mcp_guard_ready(live && !guard.observed_exit(), valid, text.len,
			timer.elapsed().milliseconds(), 5000) {
			1 { time.sleep(time.millisecond) }
			2 { return }
			else { return error(room_launch_failed) }
		}
	}
}

// Resolve the reviewed digest immediately before launch, after the
// guard has acknowledged. Removal, failure or a lost guard fails closed.
pub fn launch_mcp(resolve fn () !string) !&RoomProcess {
	mut guard := spawn_piped(os.executable(), [mcp_guard_arg], {
		'LC_ALL': 'C'
		'HASHISH_MCP_GUARD': '1'
	}, true, '', false)!
	defer { guard.close() }
	await_mcp_guard(mut guard)!
	path := resolve()!
	_, live := mcp_guard_status(guard.pid)
	if !live { return error(room_launch_failed) }
	mut peer := spawn_grouped_at(path, [], {'LC_ALL':'C'}, true, '', os.dir(path), guard.pid)!
	peer.guard_pid = guard.pid
	peer.guard_fd = guard.input
	guard.pid = 0
	guard.input = -1
	return peer
}
