module roomterminal

// A stream is a public correlation id. It never authorizes a machine
// operation. The caller owns the signed-in shell and resolves programs
// from the trusted machine registry for that session.
import hashish.internal.contracts

fn (s &ShellState) current(stream string) bool {
	return !s.pane.stopped && stream != '' && stream == s.stream
}

pub fn (shell PaneShell) attach(stream string, program TerminalProgram) ! {
	mut s := shell.state
	m := program.state.machine
	if !s.current(stream) || s.link.status() != 'connecting'
		|| m.product != s.product || m.room != s.room || m.terminal != s.selected.terminal {
		return error(store_refused)
	}
	viewer := program.watch_mode(s.principal, s.mode) or {
		if s.current(stream) { shell.lost(stream, 'forbidden', 4403)! }
		return error(store_refused)
	}
	if !contracts.pane_bind(s.mode, s.current(stream), viewer.view.use)
		|| !s.link.opened(s.link.attempt) {
		viewer.disconnect()
		return error(store_refused)
	}
	s.viewer = viewer
}

// TerminalLink classifies disconnects. A retry gets a different stream
// before another socket is resolved. Terminal refusal waits for a new
// access snapshot. Only a real exit batch may retain the last screen.
pub fn (shell PaneShell) lost(stream string, refusal string, code int) !bool {
	mut s := shell.state
	if !s.current(stream) || s.finished { return false }
	retry := s.link.disconnected(s.link.attempt, refusal, code)
	if retry {
		s.next_stream()!
	} else {
		s.drop_stream()
	}
	return retry
}

pub fn (shell PaneShell) read(stream string) !TerminalBatch {
	mut s := shell.state
	if !s.current(stream) { return error(store_refused) }
	viewer := s.viewer or { return error(store_refused) }
	batch := viewer.poll() or {
		shell.lost(stream, '', 1012)!
		return error(store_refused)
	}
	if !s.current(stream) { return error(store_refused) }
	if batch.code != 0 && batch.code != 4000 {
		shell.lost(stream, '', batch.code)!
		return TerminalBatch{ code: batch.code }
	}
	for e in batch.events {
		match e.kind {
			'snapshot' { s.restored = true }
			'driving' { s.drive = e.drive }
			'ended' {
				s.finished = true
				s.drive = 0
				s.keyboard = TerminalKeyboard{}
				s.viewer = none
				if e.known { s.selected = ToolWindow{ ...s.selected, code: e.exit_code } }
			}
			else {}
		}
	}
	return batch
}

pub fn (shell PaneShell) acknowledge(stream string, bytes i64) ! {
	s := shell.state
	if !s.current(stream) || s.finished { return error(store_refused) }
	viewer := s.viewer or { return error(store_refused) }
	viewer.acknowledge(bytes)!
}

// Only a trusted emulator may turn authorized deliveries into frames.
// A successful viewer check precedes each live paint. The host supplies
// the final paint from an ended batch until its listing is retired.
pub fn (shell PaneShell) draw(stream string, frame ScreenFrame, now i64) !ScreenPaint {
	s := shell.state
	if !s.current(stream) || !s.restored { return error(store_refused) }
	if !s.finished {
		viewer := s.viewer or { return error(store_refused) }
		code := viewer.refresh(false)!
		if code != 0 {
			shell.lost(stream, '', code)!
			return error(store_refused)
		}
	}
	if !s.current(stream) { return error(store_refused) }
	display := s.display or { return error(store_refused) }
	if s.mode == 3 {
		box := ScreenBox{ ...frame.box, pan: true }
		paint := display.draw(ScreenFrame{ ...frame, box: box }, now)!
		return ScreenPaint{ ...paint, pan_width: frame.cols * box.cell_width }
	}
	return display.draw(frame, now)!
}

fn (s &ShellState) writable(stream string) bool {
	return contracts.pane_send(s.mode, s.current(stream), s.link.status() == 'connected',
		!s.finished && s.selected.ended < 0, s.restored)
}

pub fn (shell PaneShell) input(stream string, e TerminalEvent) !TerminalInputResult {
	mut s := shell.state
	if !s.writable(stream) { return TerminalInputResult{ clear: true } }
	viewer := s.viewer or { return error(store_refused) }
	edit := s.keyboard.scoped(e)!
	if edit.data.len > 0 && !viewer.input(edit.data)! {
		if viewer.view.code != 0 { shell.lost(stream, '', viewer.view.code)! }
		return TerminalInputResult{ clear: true }
	}
	return TerminalInputResult{ handled: edit.handled, clear: edit.clear, sent: edit.data.len }
}

pub fn (shell PaneShell) resize(stream string, columns int, rows int) !bool {
	s := shell.state
	if !s.writable(stream) || s.drive == 0 { return false }
	viewer := s.viewer or { return error(store_refused) }
	changed := viewer.resize(s.drive, columns, rows)!
	if viewer.view.code != 0 { shell.lost(stream, '', viewer.view.code)! }
	return changed
}
