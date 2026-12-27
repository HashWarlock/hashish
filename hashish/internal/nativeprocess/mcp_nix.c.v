module nativeprocess

#include <pthread.h>
#include <signal.h>
#include <errno.h>

#define hashish_pipe_mask sigset_t
#define hashish_empty_set sigemptyset
#define hashish_add_signal sigaddset
#define hashish_signal_pending sigpending
#define hashish_signal_member sigismember
#define hashish_thread_mask pthread_sigmask
#define hashish_signal_wait sigwait

@[typedef]
struct C.hashish_pipe_mask {}

fn C.hashish_empty_set(&C.hashish_pipe_mask) i32
fn C.hashish_add_signal(&C.hashish_pipe_mask, i32) i32
fn C.hashish_signal_pending(&C.hashish_pipe_mask) i32
fn C.hashish_signal_member(&C.hashish_pipe_mask, i32) i32
fn C.hashish_thread_mask(i32, &C.hashish_pipe_mask, &C.hashish_pipe_mask) i32
fn C.hashish_signal_wait(&C.hashish_pipe_mask, &i32) i32

pub fn launch_pinned(path string) !&RoomProcess {
	return spawn_piped(path, [], {
		'LC_ALL': 'C'
	}, true, '', true)!
}

// A disappearing peer must never terminate the embedding host. Block
// SIGPIPE only on this writer, consuming a newly generated signal on
// EPIPE and preserving both the original mask and an older pending signal.
pub fn (p &RoomProcess) send_frame(line string) bool {
	if p.input < 0 || line.len < 2 || line.len > 4096 { return false }
	mut blocked := C.hashish_pipe_mask{}
	mut previous := C.hashish_pipe_mask{}
	mut pending := C.hashish_pipe_mask{}
	C.hashish_empty_set(&blocked)
	C.hashish_add_signal(&blocked, C.SIGPIPE)
	if C.hashish_thread_mask(C.SIG_BLOCK, &blocked, &previous) != 0 { return false }
	defer { C.hashish_thread_mask(C.SIG_SETMASK, &previous, unsafe { nil }) }
	if C.hashish_signal_pending(&pending) != 0 { return false }
	old := C.hashish_signal_member(&pending, C.SIGPIPE) != 0
	written := C.write(i32(p.input), line.str, uint(line.len))
	if written < 0 && C.errno == C.EPIPE && !old
		&& C.hashish_signal_pending(&pending) == 0 && C.hashish_signal_member(&pending, C.SIGPIPE) == 1 {
		mut received := i32(0)
		C.hashish_signal_wait(&blocked, &received)
	}
	return written == line.len
}
