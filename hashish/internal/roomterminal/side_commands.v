module roomterminal

// Pi terminals/commands.ts and side-commands.tsx (MIT, docs/vroom/PI-LICENSE).
// The view supplies a fresh scope from its held session and machine list.
// A menu item or a hotkey cannot confer Use on the session's machine.
import hashish.internal.contracts

pub struct TerminalSide {
pub:
	held     bool
	machine  string
	folder   string
	machines []TerminalAccess
	epoch    i64
}

pub struct TerminalCommand {
pub:
	id    string
	title string
	key   string
}

@[noinit]
pub struct TerminalStart {
	call  PaneCall
	epoch i64
pub:
	machine string
	folder  string
	scheme  string
	cols    int
	rows    int
}

fn (p TerminalPane) offers(visit ScreenVisit, scope TerminalSide) !int {
	current := !p.stopped && p.visit != '' && p.visit == visit.token
	located := valid_location(scope.machine, scope.folder)
	use := terminal_choices(scope.machine, scope.machines)!.here
	return contracts.side_offers(current, scope.held, located, use, scope.epoch)
}

pub fn (p TerminalPane) side_commands(visit ScreenVisit, scope TerminalSide, t TerminalMessages) ![]TerminalCommand {
	available := p.offers(visit, scope)!
	if available == 0 { return []TerminalCommand{} }
	mut out := [TerminalCommand{'pi.terminals.open', t.text('openTerminal')!, ''}]
	if available == 2 {
		out << TerminalCommand{'pi.terminals.new', t.text('newTerminal')!, 'mod+shift+t'}
	}
	return out
}

// Opening an existing pane keeps its current selection. The host moves
// keyboard focus into that pane. Creation starts with the page's scheme.
pub fn (p TerminalPane) open_side(visit ScreenVisit) !PaneUpdate {
	if p.stopped || p.visit == '' || p.visit != visit.token { return error(store_refused) }
	return PaneUpdate{'focus', p.shown, ''}
}

pub fn (mut p TerminalPane) start_side(visit ScreenVisit, scope TerminalSide, scheme string) !TerminalStart {
	if scheme !in ['light', 'dark'] || p.offers(visit, scope)! != 2 { return error(store_refused) }
	call := p.begin('open', '', true, false)!
	return TerminalStart{call, scope.epoch, scope.machine, scope.folder, scheme, 80, 24}
}

pub fn (mut p TerminalPane) finish_side(start TerminalStart, scope TerminalSide, success bool, id string) !PaneUpdate {
	available := p.offers(ScreenVisit{start.call.visit}, scope) or { 0 }
	current := contracts.side_accept(available == 2, scope.machine == start.machine, scope.folder == start.folder,
		start.epoch, scope.epoch)
	return p.complete(start.call, current, success, id, false, '')!
}
