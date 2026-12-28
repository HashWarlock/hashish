module roomterminal

// One producer window per attachment. Based on Roam's terminals/viewer.ts
// (MIT, docs/vroom/PI-LICENSE). The producer owns the current screen.
// A slow viewer never needs a backlog of the application's missed output.
import hashish.internal.contracts

pub struct TerminalWindow {
mut:
	opened    bool
	owed      i64
	lag       i64
	behind    bool
	requested bool
}

// Record each successfully enqueued snapshot, including the first.
// Old debt stays ahead of the snapshot and cannot consume a new window.
pub fn (mut w TerminalWindow) snapshot(size int) ! {
	total := contracts.terminal_bill(w.owed, size)
	if total < 0 { return error('Invalid terminal snapshot') }
	w.owed = total
	w.lag = 0
	w.behind = false
	w.requested = false
	w.opened = true
}

// Reserve the bytes before sending. A false return means skip this
// delivery. On transport failure discard the window with its socket.
pub fn (mut w TerminalWindow) output(size int) !bool {
	if !w.opened { return error('Terminal snapshot required') }
	if w.behind { return false }
	total := contracts.terminal_bill(w.owed, size)
	if total < 0 { return error('Invalid terminal delivery') }
	w.owed = total
	w.lag += size
	w.behind = contracts.terminal_flow(false, w.lag) == 1
	return true
}

// True requests exactly one replacement snapshot. Stay paused until
// snapshot() succeeds. Ignore any credit beyond what was actually sent.
pub fn (mut w TerminalWindow) acknowledge(bytes i64) !bool {
	left := contracts.terminal_remaining(w.owed, bytes)
	if !w.opened || left < 0 || bytes > 9007199254740991 {
		return error('Invalid terminal acknowledgement')
	}
	w.owed = left
	w.lag = contracts.terminal_lag(left, w.lag)
	if !w.requested && contracts.terminal_flow(w.behind, w.lag) == 2 {
		w.requested = true
		return true
	}
	return false
}

// Also send a final snapshot before an ended event if this is true.
pub fn (w &TerminalWindow) behind() bool {
	return w.behind
}

pub fn (w &TerminalWindow) outstanding() i64 {
	return w.owed
}
