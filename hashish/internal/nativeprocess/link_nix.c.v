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
