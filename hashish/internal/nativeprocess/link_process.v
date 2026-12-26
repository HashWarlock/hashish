module nativeprocess

import encoding.base64
import time

// Keep the read-only worker control API separate. Only a pinned text link
// receives frames. Reuse the supervisor's handle allowlist and cleanup.
@[noinit]
pub struct LinkProcess {
mut:
	child &RoomProcess
}

pub fn launch_link(room string, root string, policy string, env map[string]string) !&LinkProcess {
	if env['HASHISH_ROOM_BINDING'] == '' { return error('Missing link binding') }
	mut args := ['vroom', 'link', room, 'text', '--root=' + root]
	if policy != '' { args << '--policy=' + policy }
	return &LinkProcess{child: launch_room(args, env)!}
}

// Only a hello, one hold, one ack or a heartbeat at a time. Each fits
// within POSIX's minimum PIPE_BUF and the Windows 64 KiB input pipe.
pub fn (mut link LinkProcess) send(frame []u8) bool {
	if frame.len < 1 || frame.len > 381 { return false }
	line := base64.encode(frame) + '\n'
	return link.child.write_link(line) == line.len
}

pub fn (mut link LinkProcess) poll() !(bool, string, int, int) {
	alive, data, diagnostics := link.child.poll()!
	return alive, data, diagnostics, if alive { 0 } else { link.child.finish() }
}

pub fn (mut link LinkProcess) close() {
	link.child.shutdown()
	// Allow an in-flight read to finish and observe EOF. Never block on
	// a full output pipe or on a stalled child during replacement.
	clock := time.new_stopwatch()
	for clock.elapsed() < time.second {
		alive, data, _ := link.child.poll() or { break }
		if !alive { break }
		if data == '' { time.sleep(5 * time.millisecond) }
	}
	link.child.close()
}
