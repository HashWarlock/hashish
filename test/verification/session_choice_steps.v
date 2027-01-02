module contracts

fn session_agent_report_step(registered bool, root bool, held bool, whole bool, present bool, ended bool) bool
	ensures
		!result
{
	added := session_register_agent(root, false, registered, held)
	return added && session_end_choice(root, added, whole, present, ended)
}

fn session_choice_write_step(main bool, listed bool, registered bool, live bool, same bool, authorized bool) bool
	ensures
		!result || (main && live && same && authorized)
{
	both := session_choice_scope(true, true, main, listed, registered) == 3
	return session_choice_commit(live, same, authorized, both, false, true)
}

fn session_worker_default_step(live bool, same bool, authorized bool, matched bool) bool
	ensures
		!result
{
	return session_choice_commit(live, same, authorized, matched, true, true)
}

fn session_agent_reset_step(supplied bool, available bool) int
	ensures
		result == 2 || result == 1 || result == 3
		supplied || (available && result == 3) || (!available && result == 1)
{
	return session_model_source(false, true, supplied, available)
}

fn session_name_reuse_step(main bool, reserved bool, registered bool, taken bool) bool
	ensures
		!result
{
	added := session_register_agent(main, reserved, registered, taken)
	return added && session_archive_choice(true, false, true, false, added)
}

fn session_repeat_folder_step(now i64, earlier i64, order int, rank int) bool
	ensures
		!result
{
	first := session_remember_folder(true, true, now, -1, rank)
	newer := session_folder_precedes(now, earlier, order)
	return first && newer && session_remember_folder(true, true, earlier, now, rank)
}

fn session_folder_tie_step(at i64, order int) bool
	ensures
		!result || order > 0
{
	rank := if session_folder_precedes(at, at, order) { 4 } else { 5 }
	return session_remember_folder(true, true, at, -1, rank)
}
