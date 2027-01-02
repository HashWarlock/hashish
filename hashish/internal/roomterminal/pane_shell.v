module roomterminal

// Pi terminals-pane.tsx, terminal-mark.tsx and terminal-footer.tsx
// (MIT, docs/vroom/PI-LICENSE). One serialized owner per signed-in
// session. Supply only host-authorized, ordered snapshots. Never decode
// machine permissions or program handles from a browser event.
import hashish.internal.contracts
import hashish.internal.model { valid_principal }
import hashish.internal.roomfs
import rand

pub struct PaneSnapshot {
pub:
	sequence i64
	now      i64
	route    string
	own      string
	loading  bool
	narrow   bool
	touch    bool
	windows  []ToolWindow
	machines []TerminalAccess
	screens  []PaneScreen
}

pub struct PaneRow {
pub:
	terminal string
	label    string
	close    string
	unseen   bool
	ended    bool
}

pub struct PaneView {
pub:
	session  string
	revision i64
	stream   string
	shown    string
	narrow   bool
	state    string
	status   string
	note     string
	watching string
	input    bool
	keys     bool
	again    bool
	may_open bool
	other    []string
	rows     []PaneRow
	words    map[string]string
}

@[noinit]
pub struct PaneShell {
	state &ShellState
}

struct ShellState {
	principal string
	product   string
	room      string
	session   string
	text      TerminalMessages
mut:
	pane            TerminalPane
	sequence        i64
	revision        i64
	stream          string
	machine         string
	mode            int
	model           PaneView
	selected        ToolWindow
	reachable       bool
	link            TerminalLink
	display         ?TerminalDisplay
	viewer          ?TerminalViewer
	keyboard        TerminalKeyboard
	restored        bool
	finished        bool
	drive           i64
	own             string
	windows         map[string]ToolWindow
	access          map[string]string
	pending_machine string
	pending_row     string
}

pub fn terminal_shell(principal string, product string, room string, text TerminalMessages) !PaneShell {
	if !valid_principal(principal) || !roomfs.valid_product(product) || !roomfs.valid_room(room) {
		return error(store_refused)
	}
	return PaneShell{&ShellState{
		principal: principal
		product:   product
		room:      room
		session:   rand.uuid_v4()
		text:      text
	}}
}

fn (mut s ShellState) drop_stream() {
	s.stream = ''
	s.keyboard = TerminalKeyboard{}
	s.restored = false
	s.drive = 0
	if d := s.display { d.stop() }
	s.display = none
	if v := s.viewer { v.disconnect() }
	s.viewer = none
}

pub fn (shell PaneShell) retire() {
	mut s := shell.state
	s.pane.retire()
	s.link.stop()
	s.drop_stream()
	s.model = PaneView{}
	s.selected = ToolWindow{}
	s.mode = 0
	s.windows.clear()
	s.access.clear()
	s.own = ''
	s.pending_machine = ''
	s.pending_row = ''
}

fn (mut s ShellState) next_stream() ! {
	s.drop_stream()
	s.link.start()!
	d := s.pane.bind_display(s.pane.screen_visit()!, s.selected.terminal)!
	s.display = d
	s.stream = d.stream()
}

// A missing address is reported alongside the fallback, unlike the
// strict shown_terminal() used by actions that must match a specific id.
fn (mut s ShellState) accept(a PaneSnapshot) ! {
	if a.windows.len > 32768 || a.machines.len > 32768 || a.screens.len > 32768
		|| (a.route != '' && !valid_terminal_id(a.route)) || !safe_label(a.own, 256) {
		return error(store_refused)
	}
	machines := if a.loading { []TerminalAccess{} } else { a.machines }
	choices := terminal_choices(a.own, machines)!
	mut access := map[string]string{}
	for m in machines { access[m.machine] = m.access }
	mut indexed := map[string]ToolWindow{}
	for w in a.windows {
		if !safe_label(w.name, 60) || w.number < 1 || w.machine == '' || !safe_label(w.machine, 256) {
			return error(store_refused)
		}
		indexed[w.terminal] = w
	}
	named := a.route in indexed
	id := shown_terminal(a.windows, if named { a.route } else { '' })!
	selected := indexed[id] or { ToolWindow{} }
	role := access[selected.machine]
	mode := contracts.pane_access(id != '', a.loading, role in ['read', 'use'], role == 'use')
	changed := s.pane.visit == '' || s.selected.terminal != id || s.machine != selected.machine
		|| mode != s.mode || s.selected.opened != selected.opened
	if changed {
		s.link.stop()
		s.drop_stream()
		s.finished = false
		s.pane.visit_terminal(id)!
		s.link = TerminalLink{}
	}
	s.replace_listing(indexed, a.own, access)
	s.mode = mode
	s.selected = selected
	s.machine = selected.machine
	// The session list can outlive machine access. Hide program titles
	// and activity for any machine the viewer no longer has access to.
	mut visible := []PaneScreen{cap: a.screens.len}
	for screen in a.screens {
		row := indexed[screen.terminal] or { continue }
		if access[row.machine] in ['read', 'use'] { visible << screen }
	}
	list := s.pane.observe_screens(s.pane.screen_visit()!, a.sequence, a.windows, visible, a.now)!
	s.reachable = id !in list.unavailable
	if changed && mode >= 3 { s.next_stream()! }
	mut unseen := map[string]bool{}
	for term in list.unseen { unseen[term] = true }
	mut base := map[string]string{}
	mut counts := map[string]int{}
	for w in a.windows {
		name := if w.name == '' { list.titles[w.terminal] } else { w.name }
		base[w.terminal] = name
		counts[name]++
	}
	mut rows := []PaneRow{cap: a.windows.len}
	for w in a.windows {
		name := base[w.terminal]
		label := if name == '' {
			s.text.text('untitled', w.number.str())!
		} else if counts[name] > 1 {
			s.text.text('numbered', name, w.number.str())!
		} else {
			name
		}
		ended := w.ended >= 0
		close := if access[w.machine] == 'use' {
			s.text.text(if ended { 'remove' } else { 'kill' }, w.number.str())!
		} else {
			''
		}
		rows << PaneRow{w.terminal, label, close, unseen[w.terminal] && access[w.machine] in [
			'read',
			'use',
		], ended}
	}
	mut words := map[string]string{}
	for key in ['empty', 'noTerminals', 'terminals', 'newTerminal', 'newTerminalOn', 'input', 'keys',
		'killAct', 'resizeList', 'watchingWhy', 'startAgain', 'unseen', 'ctrl', 'esc', 'tabKey',
		'left', 'right', 'up', 'down'] {
		words[key] = s.text.text(key)!
	}
	s.model = PaneView{
		session:  s.session
		shown:    id
		narrow:   a.narrow
		rows:     rows
		note:     if !named && a.route != '' { s.text.text('noTerminal')! } else { '' }
		watching: if mode == 3 { s.text.text('watching')! } else { '' }
		input:    mode == 4 && selected.ended < 0
		keys:     mode == 4 && selected.ended < 0 && a.touch
		again:    mode == 4 && selected.ended >= 0
		may_open: choices.here
		other:    choices.others
		words:    words
	}
}

// A stale snapshot cannot roll access back. A malformed newer snapshot
// could carry a revocation, so fail closed and require a new subscription.
pub fn (shell PaneShell) update(a PaneSnapshot) !PaneView {
	mut s := shell.state
	if !contracts.display_accept(!s.pane.stopped, s.sequence, a.sequence, true) {
		return error(store_refused)
	}
	s.accept(a) or {
		shell.retire()
		return error(store_refused)
	}
	s.sequence = a.sequence
	return shell.view()!
}

pub fn (shell PaneShell) view() !PaneView {
	mut s := shell.state
	if s.pane.stopped || s.sequence == 0 || s.revision >= 9007199254740991 {
		return error(store_refused)
	}
	s.revision++
	ended := s.selected.ended >= 0 || s.finished
	failed := s.mode == 2 || s.link.status() == 'stopped'
	live := s.link.status() == 'connected' && s.restored
	state := if s.mode == 0 {
		'empty'
	} else if s.mode == 1 {
		'waiting'
	} else if ended {
		'ended'
	} else if failed {
		'failed'
	} else if live {
		'connected'
	} else {
		'connecting'
	}
	status := if s.mode == 0 {
		''
	} else {
		match contracts.pane_footer(ended, s.reachable, failed, live) {
			1 { s.text.text('running')! }
			2 { s.text.text('cantShow')! }
			3 { s.text.text('unreachable')! }
			4 {
				if code := s.selected.code {
					s.text.text('exited', code.str())!
				} else {
					s.text.text('exitedUnknown')!
				}
			}
			else { s.text.text('connecting')! }
		}
	}
	return PaneView{
		...s.model
		revision: s.revision
		stream:   s.stream
		state:    state
		status:   status
		input:    s.model.input && !ended && !failed
		keys:     s.model.keys && !ended && !failed
		rows:     s.model.rows.clone()
		other:    s.model.other.clone()
		words:    s.model.words.clone()
	}
}
