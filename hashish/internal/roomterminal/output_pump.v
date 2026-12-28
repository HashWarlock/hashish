module roomterminal

// Port of Roam terminals/output-pump.ts, terminal-session.ts and the
// acknowledgement timer in attach-socket.ts (MIT, docs/vroom/PI-LICENSE).
import hashish.internal.contracts

pub struct TerminalProgress {
pub:
	parsed   int
	pending  int
	due      int
	steps    int
	restored bool
	drawn    bool
	queued   bool
}

fn (mut r AttachmentState) credit(count int) ! {
	next := contracts.terminal_credit(r.pending, r.due, count)
	if next < 0 { return error(terminal_unavailable) }
	if r.due == 0 && next > 0 { r.since = r.clock()! }
	r.pending -= count
	r.due = next
}

fn (mut r AttachmentState) flush() ! {
	bytes := contracts.terminal_flush(r.due, r.clock()! - r.since, !r.closed)
	if bytes < 0 { return error(terminal_unavailable) }
	if bytes == 0 { return }
	r.check(false)!
	// Consume credit before calling out. An ambiguous send failure closes
	// the connection, never retransmitting a delta on this or a new link.
	r.due = 0
	r.host.acknowledge(bytes) or { return error(terminal_unavailable) }
	if r.closed { return error(terminal_unavailable) }
}

// A replacement snapshot supersedes pending output on this connection.
// Count discarded bytes once. A reconnection uses a new handle instead.
pub fn (s TerminalAttachment) snapshot(columns int, rows int, bytes []u8) ! {
	mut r := s.state
	r.enter()!
	mut ok := false
	defer { r.leave(ok) }
	if !contracts.terminal_size(columns, rows) || !contracts.terminal_capacity(0, 0, bytes.len, true) {
		return error(terminal_unavailable)
	}
	r.credit(r.pending)!
	r.discard()
	r.flush()!
	r.queue << TerminalStep{ kind: 'reset', columns: columns, rows: rows }
	r.queue << TerminalStep{ kind: 'bytes', bytes: bytes.clone() }
	r.queue << TerminalStep{ kind: 'restored' }
	r.pending = bytes.len
	r.started = true
	ok = true
}

// The transport can reuse the packet immediately after delivery.
pub fn (s TerminalAttachment) output(bytes []u8) ! {
	s.enqueue(TerminalStep{ kind: 'bytes', bytes: bytes })!
}

// This is a size notification from the attached session. It grants no
// authority to change the size of another viewer's terminal.
pub fn (s TerminalAttachment) resize(columns int, rows int) ! {
	s.enqueue(TerminalStep{ kind: 'size', columns: columns, rows: rows })!
}

fn (s TerminalAttachment) enqueue(step TerminalStep) ! {
	mut r := s.state
	r.enter()!
	mut ok := false
	defer { r.leave(ok) }
	if !r.started || !contracts.terminal_capacity(r.queue.len - r.head, r.pending, step.bytes.len,
		false) || (step.kind == 'size' && !contracts.terminal_size(step.columns, step.rows)) {
		return error(terminal_unavailable)
	}
	r.queue << TerminalStep{ ...step, bytes: step.bytes.clone() }
	r.pending += step.bytes.len
	ok = true
}

fn (mut r AttachmentState) pop() {
	r.queue[r.head] = TerminalStep{}
	r.head++
	r.offset = 0
	if r.head == r.queue.len {
		r.queue.clear()
		r.head = 0
	} else if r.head >= 64 && r.head * 2 >= r.queue.len {
		r.queue = r.queue[r.head..].clone()
		r.head = 0
	}
}

fn (mut r AttachmentState) apply_next() !int {
	r.check(false)!
	item := r.queue[r.head]
	n := contracts.terminal_slice(item.bytes.len, r.offset)
	if n < 0 { return error(terminal_unavailable) }
	step := TerminalStep{ ...item, bytes: item.bytes[r.offset..r.offset + n] }
	r.host.apply(step) or { return error(terminal_unavailable) }
	if r.closed { return error(terminal_unavailable) }
	if item.kind == 'restored' { r.restored = true }
	r.offset += n
	if r.offset == item.bytes.len { r.pop() }
	return n
}

// Call once per display frame. Keep ticking with no output while due is
// nonzero, so small writes receive credit after 50 ms. A parser may need
// several frames to restore a snapshot. Only publish the complete screen.
pub fn (s TerminalAttachment) frame(ready bool) !TerminalProgress {
	mut r := s.state
	r.enter()!
	mut ok := false
	defer { r.leave(ok) }
	start := r.clock()!
	mut steps, mut parsed := 0, 0
	for contracts.terminal_frame(ready, r.head < r.queue.len, steps, r.clock()! - start) {
		parsed += r.apply_next()!
		steps++
	}
	r.credit(parsed)!
	r.flush()!
	draw := steps > 0 && r.restored
	if draw {
		r.check(false)!
		r.host.draw() or { return error(terminal_unavailable) }
		if r.closed { return error(terminal_unavailable) }
	}
	ok = true
	return TerminalProgress{
		parsed:   parsed
		pending:  r.pending
		due:      r.due
		steps:    steps
		restored: r.restored
		drawn:    draw
		queued:   r.head < r.queue.len
	}
}
