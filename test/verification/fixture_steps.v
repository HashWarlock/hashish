module contracts

fn fixture_transfer_step(stopped bool, failed bool, replaced bool) int
	ensures
		result != 2 || (stopped && failed && !replaced)
		(result == 1) == (stopped && !failed && !replaced)
{
	handed := fixture_handoff(true, stopped, failed, false, false, !replaced)
	return fixture_dispose(stopped, handed, false, !replaced)
}

fn fixture_repeat_step(handed bool, same bool) int
	ensures
		result != 2
{
	action := fixture_dispose(true, handed, false, same)
	return fixture_dispose(true, handed, action == 2, same)
}

fn fixture_closed_issue_step(registered bool, bearer bool) bool
	ensures
		!result
{
	issued := fixture_issue(true, true, registered, 0)
	return fixture_identity(true, false, bearer, issued)
}

fn fixture_worker_issue_step(session bool, idle int) bool
	ensures
		!result
{
	available := fixture_runtime(2, session, idle)
	return fixture_issue(false, available > 0, true, 0)
}

fn fixture_exclusion_step(registered bool, count int) bool
	ensures
		!result
{
	decision := fixture_select(registered, true, true, false, count)
	return fixture_worker(true, decision == 2, false, true, 1)
}

fn fixture_replay_step(cursor int, generated bool) int
	ensures
		cursor < 0 || cursor >= 8 || result == cursor
		(cursor >= 0 && cursor < 8) || result == -1
{
	next := fixture_consume(cursor, 8, generated, false)
	return fixture_answer(next, 8, false)
}

fn fixture_exhausted_step(repeat bool) int
	ensures
		(result == 2) == repeat
		(result == -1) == !repeat
{
	next := fixture_consume(2, 3, true, true)
	return fixture_answer(next, 3, repeat)
}

fn fixture_tool_step(cursor int) int
	ensures
		result == -1 || result == cursor
{
	initial := fixture_answer(cursor, 3, false)
	return fixture_consume(initial, 3, false, true)
}

fn fixture_stop_step(live bool, done bool) int
	ensures
		result == 0
{
	current := fixture_identity(true, false, true, true)
	return fixture_drive(current, live, done, true, 0)
}

fn fixture_many_step(count int, valid bool) int
	ensures
		(result == 2) == (count >= 1 && count <= 8 && valid)
{
	calls := fixture_calls(false, true, count, valid)
	return fixture_drive(true, true, false, calls, 1)
}
