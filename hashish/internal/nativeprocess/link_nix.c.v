module nativeprocess

import os

#include <poll.h>
#include <errno.h>

struct C.pollfd {
	fd      i32
	events  i16
	revents i16
}

fn C.poll(&C.pollfd, uint, i32) i32

// The foreground CLI handles SIGPIPE. Report the actual count, including
// a short write, so no summary is acknowledged on a failed output stream.
fn write_link_line(fd int, line string) int {
	if fd < 0 || line.len < 1 || line.len > 512 { return -1 }
	for {
		n := C.write(i32(fd), line.str, uint(line.len))
		if n < 0 && C.errno == C.EINTR { continue }
		return int(n)
	}
	return -1
}

fn (p &RoomProcess) write_link(line string) int {
	return write_link_line(p.input, line)
}

pub fn write_follow_summary(line string) int {
	return write_link_line(1, line)
}

// Wait for one bounded stdin chunk or a timer tick. A hangup with queued
// bytes must drain those bytes before EOF. No background read survives exit.
pub fn link_input() !(string, bool) {
	mut fd := C.pollfd{ fd: 0, events: i16(C.POLLIN) }
	state := C.poll(&fd, 1, 100)
	if state == 0 || (state < 0 && C.errno == C.EINTR) { return '', false }
	if state < 0 { return error('Link poll failed') }
	chunk, size := os.fd_read(0, 4096)
	if size < 0 { return error('Link read failed') }
	return chunk, size == 0
}
