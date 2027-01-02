module contracts

// Roam terminals-pane.tsx, terminal-footer.tsx and key-dispatch.ts.
// MIT, docs/vroom/PI-LICENSE. A pane is bound to one trusted host.
// 0 empty, 1 waiting for the machine list, 2 denied, 3 watch, 4 use.
pub fn pane_access(shown bool, loading bool, read bool, use bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == !shown
		(result == 1) == (shown && loading)
		(result == 2) == (shown && !loading && !read)
		(result == 3) == (shown && !loading && read && !use)
		(result == 4) == (shown && !loading && read && use)
{
	if !shown { return 0 }
	if loading { return 1 }
	if !read { return 2 }
	if use { return 4 }
	return 3
}

// The host must also check the bound program's product, room, terminal
// and principal. Never substitute a more powerful viewer for a watcher.
pub fn pane_bind(mode int, same bool, use bool) bool
	ensures
		result == (same && ((mode == 3 && !use) || (mode == 4 && use)))
		!result || mode >= 3 && mode <= 4
		!result || (use == (mode == 4))
{
	return same && ((mode == 3 && !use) || (mode == 4 && use))
}

pub fn pane_send(mode int, current bool, connected bool, running bool, restored bool) bool
	ensures
		result == (mode == 4 && current && connected && running && restored)
		!result || current && connected
		!result || running && restored
{
	return mode == 4 && current && connected && running && restored
}

// The nearest terminal keeps a control character even when a page
// shortcut matches. A zoom shortcut remains the page's.
pub fn pane_keeps(ctrl bool, alt bool, meta bool, shift bool, character bool, place bool) bool
	ensures
		result == (ctrl && !alt && !meta && (character || (!shift && place)))
		!result || !shift || character
{
	if !ctrl || meta || alt { return false }
	return character || (!shift && place)
}

// 0 connecting, 1 running, 2 display failure, 3 machine unreachable,
// 4 ended. The last run outranks late connection notices.
pub fn pane_footer(ended bool, reachable bool, failed bool, live bool) int
	ensures
		result >= 0 && result <= 4
		(result == 4) == ended
		(result == 3) == (!ended && !reachable)
		(result == 2) == (!ended && reachable && failed)
		(result == 1) == (!ended && reachable && !failed && live)
{
	if ended { return 4 }
	if !reachable { return 3 }
	if failed { return 2 }
	if live { return 1 }
	return 0
}

// 1 select an existing row, 2 choose a machine, 3 open, 4 restart,
// 5 close, 6 confirm. A confirmation refers to a current busy row.
pub fn pane_action(current bool, kind int, listed bool, allowed bool, ended bool, busy bool) bool
	ensures
		!result || current
		!result || (kind >= 1 && kind <= 6)
		!result || kind == 1 || allowed
		!result || kind == 2 || kind == 3 || listed
		!result || kind != 4 || ended
		!result || kind != 6 || busy
		!current || kind != 1 || !listed || result
{
	if !current || kind < 1 || kind > 6 { return false }
	if kind == 1 { return listed }
	if !allowed { return false }
	if kind == 2 || kind == 3 { return true }
	if !listed { return false }
	if kind == 4 { return ended }
	if kind == 6 { return busy }
	return true
}
