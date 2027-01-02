module roomterminal

// Pi terminals/pane-controls.ts, terminals-pane.tsx, attach-socket.ts
// and list-width.ts (MIT, docs/vroom/PI-LICENSE). One controller per
// signed-in pane. The device checks permission again when executing.
import hashish.internal.contracts
import rand

pub fn shown_terminal(windows []ToolWindow, named string) !string {
	if named != '' {
		if !valid_terminal_id(named) || !windows.any(it.terminal == named) {
			return error(store_refused)
		}
		return named
	}
	for i := windows.len - 1; i >= 0; i-- {
		if windows[i].ended < 0 { return windows[i].terminal }
	}
	return if windows.len > 0 { windows.last().terminal } else { '' }
}

pub struct TerminalPane {
mut:
	visit   string
	shown   string
	pending string
	busy    string
	stopped bool
	index   ScreenIndex
}

@[noinit]
pub struct PaneCall {
	visit string
	token string
	mode  int
	id    string
}

pub struct PaneUpdate {
pub:
	kind     string = 'ignore'
	terminal string
	program  string
}

// The visit identity, not just the terminal id, distinguishes A-B-A.
pub fn (mut p TerminalPane) visit_terminal(named string) ! {
	if p.stopped || (named != '' && !valid_terminal_id(named)) { return error(store_refused) }
	p.index.leave()
	p.visit = rand.uuid_v4()
	p.shown = named
	p.pending = ''
	p.busy = ''
}

pub fn (mut p TerminalPane) begin(kind string, id string, use bool, ended bool) !PaneCall {
	if !use || p.stopped || p.visit == '' || p.pending != '' { return error(store_refused) }
	mode := match kind {
		'open' { 1 }
		'again' { 2 }
		'close', 'confirm' { 3 }
		else { return error(store_refused) }
	}
	if (mode == 1 && id != '') || (mode != 1 && !valid_terminal_id(id))
		|| (mode == 2 && !ended) || (kind == 'confirm' && (p.busy == '' || p.busy != id)) {
		return error(store_refused)
	}
	p.pending = rand.uuid_v4()
	p.busy = ''
	return PaneCall{p.visit, p.pending, mode, id}
}

pub fn (mut p TerminalPane) complete(call PaneCall, use bool, success bool, id string,
	busy bool, program string) !PaneUpdate {
	bound := call.visit == p.visit && p.pending == call.token && !p.stopped
	if bound { p.pending = '' }
	step := contracts.window_navigation(bound, use, success, call.mode, busy, p.shown == call.id)
	if step == 0 { return PaneUpdate{} }
	if step == 4 {
		if !safe_label(program, 512) { return error(store_refused) }
		p.busy = call.id
		return PaneUpdate{'ask', call.id, program}
	}
	if step == 3 { return PaneUpdate{'replace', '', ''} }
	if !valid_terminal_id(id) { return error(store_refused) }
	return PaneUpdate{if step == 1 { 'push' } else { 'replace' }, id, ''}
}

pub fn (mut p TerminalPane) dismiss() {
	p.busy = ''
}

pub fn (mut p TerminalPane) retire() {
	p.index.leave()
	p.index = ScreenIndex{}
	p.visit = ''
	p.shown = ''
	p.pending = ''
	p.busy = ''
	p.stopped = true
}

// Each reconnect needs a fresh attachment address. A callback from an
// earlier socket cannot close the current one or revive a stopped loop.
pub struct TerminalLink {
mut:
	attempt i64
	state   string = 'idle'
}

pub fn (l &TerminalLink) status() string {
	return l.state
}

pub fn (mut l TerminalLink) start() !i64 {
	if l.state !in ['idle', 'waiting'] || l.attempt == 9223372036854775807 {
		return error(store_refused)
	}
	l.attempt++
	l.state = 'connecting'
	return l.attempt
}

pub fn (mut l TerminalLink) opened(attempt i64) bool {
	if attempt != l.attempt || l.state != 'connecting' { return false }
	l.state = 'connected'
	return true
}

pub fn (mut l TerminalLink) disconnected(attempt i64, refusal string, code int) bool {
	final := refusal in ['forbidden', 'gone', 'invalid']
	stale := attempt != l.attempt || l.state !in ['connecting', 'connected']
	retry := contracts.window_retry(l.state == 'stopped', stale, final, code)
	if !stale { l.state = if retry { 'waiting' } else { 'stopped' } }
	return retry
}

pub fn (mut l TerminalLink) stop() {
	l.state = 'stopped'
}

// Layout stores a preference only when a drag ends or a key is handled.
// Retain the page value on storage failure. Bind persistence to the
// current person and device when constructing a new splitter.
pub struct ListRange {
pub:
	now int
	min int
	max int
}

pub fn list_range(measured int, width int, least int) !ListRange {
	if measured < 0 || width < 0 || width > 1000000 || measured > width || least > 1000000 {
		return error(store_refused)
	}
	if width == 0 { return ListRange{0, 0, 50} }
	share := (measured * 100 + width / 2) / width
	small := if least < 0 { 0 } else { (least * 100 + width / 2) / width }
	return ListRange{share, if small > 50 { 50 } else { small }, 50}
}

@[noinit]
pub struct TerminalSplitter {
	save fn (int) ! @[required]
mut:
	pixels  int
	pointer int = -1
	start   int
	from    int
	stored  bool
}

pub fn terminal_splitter(saved int, save fn (int) !) !TerminalSplitter {
	if saved < -1 || saved > 3000000 { return error(store_refused) }
	return TerminalSplitter{ pixels: saved, save: save, stored: true }
}

pub fn (s &TerminalSplitter) width() int {
	return s.pixels
}

pub fn (s &TerminalSplitter) saved() bool {
	return s.stored
}

fn (mut s TerminalSplitter) keep(width int) {
	s.pixels = width
	s.stored = false
	s.save(width) or { return }
	s.stored = true
}

pub fn (mut s TerminalSplitter) arrow(key string, measured int) !bool {
	if s.pointer >= 0 || key !in ['ArrowLeft', 'ArrowRight'] { return false }
	next := contracts.window_key(measured, if key == 'ArrowLeft' { 1 } else { -1 })
	if next < 0 { return error(store_refused) }
	s.keep(next)
	return true
}

pub fn (mut s TerminalSplitter) grab(pointer int, button int, x int, measured int) ! {
	if pointer < 0 || button != 0 || s.pointer >= 0 || contracts.window_width(measured, x, x) < 0 {
		return error(store_refused)
	}
	s.pointer = pointer
	s.from = x
	s.start = measured
}

pub fn (mut s TerminalSplitter) drag(pointer int, x int, end bool) ! {
	if pointer < 0 || s.pointer != pointer { return error(store_refused) }
	width := contracts.window_width(s.start, s.from, x)
	if width < 0 { return error(store_refused) }
	if end {
		s.pointer = -1
		s.keep(width)
	} else {
		s.pixels = width
		s.stored = false
	}
}

pub struct TerminalAccess {
pub:
	machine string
	access  string
}

pub struct TerminalChoices {
pub:
	here   bool
	others []string
}

// A loading machine list is represented by an empty slice. UI choices
// grant no Work permission to the host.
pub fn terminal_choices(own string, machines []TerminalAccess) !TerminalChoices {
	mut seen := map[string]bool{}
	mut here := false
	mut other := []string{}
	for m in machines {
		if m.access !in ['none', 'read', 'use'] || m.machine == '' || !safe_label(m.machine, 256)
			|| m.machine in seen {
			return error(store_refused)
		}
		seen[m.machine] = true
		if m.access != 'use' { continue }
		if m.machine == own { here = true } else { other << m.machine }
	}
	return TerminalChoices{here, other}
}
