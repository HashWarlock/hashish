module mcpclient

import hashish.internal.contracts
import hashish.internal.extensions
import time

struct Line {
mut:
	data        []u8
	diagnostics int
}

fn (mut line Line) feed(chunk string, errors int, elapsed i64, timeout int, alive bool) !bool {
	line.diagnostics += errors
	newline := chunk.index_u8(10)
	complete := newline >= 0
	single := !complete || newline == chunk.len - 1
	state := contracts.mcp_line_state(elapsed, timeout, line.data.len + chunk.len,
		line.diagnostics, alive, complete, single)
	if state == 0 { return error(refused) }
	line.data << chunk.bytes()
	return state == 2
}

fn (line Line) message() !string {
	if line.data.len < 2 || line.data.last() != 10 { return error(refused) }
	end := if line.data[line.data.len - 2] == 13 { line.data.len - 2 } else { line.data.len - 1 }
	if end < 1 || end > 262144 || line.data[..end].any(it in [0, 10, 13]) { return error(refused) }
	return line.data[..end].bytestr()
}

// The peer never gets shell arguments, a credential, the product root
// or any user-selected environment. The supervisor kills the whole group
// or job on timeout, protocol loss, failed writes and final close.
fn (mut ch Channel) line(wire string, tool string, first bool, notification bool) !string {
	if wire.len >= 4096 || wire.contains_any('\r\n\x00') { return error(refused) }
	if first {
		if ch.child != none || !ch.admitted(tool, true, true, first) { return error(refused) }
		ch.child = extensions.launch_pinned_worker(ch.peer.worker, ch.peer.worker_digest)!
	}
	mut child := ch.child or { return error(refused) }
	if !ch.admitted(tool, true, true, first) { return error(refused) }
	// An unsolicited or delayed line cannot satisfy the next request.
	live, pending, diagnostics := child.poll()!
	if !live || pending != '' || !child.send_frame(wire + '\n') { return error(refused) }
	if notification { return '' }
	timer := time.new_stopwatch()
	mut output := Line{ diagnostics: diagnostics }
	for {
		if !ch.active() { return error(refused) }
		alive, chunk, n := child.poll()!
		if output.feed(chunk, n, timer.elapsed().milliseconds(), ch.peer.timeout_ms, alive)! {
			return output.message()!
		}
		if chunk == '' { time.sleep(time.millisecond) }
	}
}
