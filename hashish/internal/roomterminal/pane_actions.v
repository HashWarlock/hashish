module roomterminal

import hashish.internal.contracts

// Browser events carry only correlation fields and a choice. Machine
// permissions come from the host snapshot. A command still needs the
// tool broker and the machine's independent execution-time grant.
pub struct PaneAction {
pub:
	session  string
	stream   string
	revision i64
	kind     string
	terminal string
	machine  string
}

pub struct PaneCommand {
pub:
	kind     string
	terminal string
	machine  string
	ticket   ?PaneCall
}

pub fn (shell PaneShell) action(a PaneAction) !PaneCommand {
	mut s := shell.state
	current := !s.pane.stopped && s.sequence > 0 && a.session == s.session
		&& a.revision == s.revision && a.stream == s.stream
	op := match a.kind {
		'show' { 1 }
		'choose' { 2 }
		'open' { 3 }
		'again' { 4 }
		'close' { 5 }
		'confirm' { 6 }
		else { return error(store_refused) }
	}
	if !current || (op != 3 && a.machine != '') || (op in [2, 3] && a.terminal != '') {
		return error(store_refused)
	}
	row := s.windows[a.terminal] or { ToolWindow{} }
	machine := if op == 3 {
		if a.machine == '' { s.own } else { a.machine }
	} else {
		row.machine
	}
	allowed := match op {
		2 { s.model.other.len != 0 }
		3 { machine != '' && ((s.model.may_open && machine == s.own) || machine in s.model.other) }
		4 { a.terminal == s.model.shown && s.model.again }
		else { s.access[row.machine] == 'use' && (!s.model.narrow || s.model.shown == a.terminal) }
	}
	ended := row.ended >= 0
	if !contracts.pane_action(current, op, row.terminal != '', allowed, ended, s.pane.busy == a.terminal) {
		return error(store_refused)
	}
	if op <= 2 { return PaneCommand{ kind: a.kind, terminal: a.terminal } }
	call := s.pane.begin(a.kind, a.terminal, allowed, ended)!
	s.pending_machine = machine
	s.pending_row = a.terminal
	return PaneCommand{a.kind, a.terminal, machine, call}
}

// An answer can race navigation, row removal, or permission loss.
// A busy response creates only a question, never an automatic retry.
pub fn (shell PaneShell) answer(ticket PaneCall, success bool, id string, busy bool, program string) !PaneUpdate {
	mut s := shell.state
	return s.pane.complete(ticket, s.access[s.pending_machine] == 'use', success, id, busy, program)!
}

pub fn (shell PaneShell) dismiss() {
	mut s := shell.state
	s.pane.dismiss()
}

fn (mut s ShellState) replace_listing(windows map[string]ToolWindow, own string, access map[string]string) {
	// Invalidate an affected operation permanently, even if its target
	// reappears with the same id and grant before the answer arrives.
	if s.pane.pending != '' || s.pane.busy != '' {
		id := if s.pane.busy != '' { s.pane.busy } else { s.pending_row }
		before := s.windows[id] or { ToolWindow{} }
		after := windows[id] or { ToolWindow{} }
		if access[s.pending_machine] != 'use' || (id != '' && (after.terminal == ''
			|| after.machine != before.machine || after.opened != before.opened || after.ended != before.ended)) {
			s.pane.pending = ''
			s.pane.dismiss()
		}
	}
	s.windows = windows.clone()
	s.access = access.clone()
	s.own = own
}
