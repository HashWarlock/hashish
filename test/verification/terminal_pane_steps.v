module contracts

fn pane_no_access(shown bool, loading bool, write bool, same bool, use bool) bool
	ensures
		result
{
	mode := pane_access(shown, loading, false, write)
	return !pane_bind(mode, same, use) && !pane_send(mode, true, true, true, true)
}

fn pane_wait(shown bool, read bool, write bool, use bool) bool
	ensures
		result
{
	mode := pane_access(shown, true, read, write)
	return !pane_bind(mode, true, use) && !pane_send(mode, true, true, true, true)
}

fn pane_role_change(read bool, write bool) bool
	ensures
		result
{
	mode := pane_access(true, false, read, write)
	return !pane_bind(mode, true, !write) && !pane_bind(mode, false, write)
		&& !pane_send(mode, false, true, true, true)
}

fn pane_observer(current bool, connected bool, running bool, restored bool) bool
	ensures
		result
{
	mode := pane_access(true, false, true, false)
	return pane_bind(mode, true, false) && !pane_send(mode, current, connected, running, restored)
}

fn pane_offline(mode int, current bool, running bool) bool
	ensures
		result
{
	return !pane_send(mode, current, false, running, true)
		&& !pane_send(mode, current, true, running, false)
}

fn pane_shortcuts(shift bool, alt bool, meta bool) bool
	ensures
		result
{
	return pane_keeps(true, false, false, false, false, true)
		&& !pane_keeps(true, alt, meta, shift, false, false)
		&& !pane_keeps(true, false, false, true, false, true)
}

fn pane_stopped(reachable bool, failed bool, live bool) bool
	ensures
		result
{
	return pane_footer(true, reachable, failed, live) == 4
		&& pane_footer(false, false, failed, live) == 3
		&& pane_footer(false, true, true, live) == 2
}

fn pane_old_action(kind int, listed bool, allowed bool, ended bool, busy bool) bool
	ensures
		result
{
	return !pane_action(false, kind, listed, allowed, ended, busy)
		&& !pane_action(true, 6, listed, allowed, ended, false)
		&& !pane_action(true, 4, listed, allowed, false, busy)
}

fn pane_only_select(kind int, listed bool, ended bool, busy bool) bool
	ensures
		result
{
	return pane_action(true, kind, listed, false, ended, busy) == (kind == 1 && listed)
}
