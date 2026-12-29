module contracts

fn runner_path_before_stop(size int, first bool, rest bool, portable bool, active bool,
	cancelled bool, pending int) bool
	ensures
		!result || (size > 0 && size <= 128 && first && rest && portable)
		!result || (active && !cancelled && pending >= 0 && pending < 64)
		!cancelled || !result
{
	literal := runner_directory(size, first, rest, portable, true)
	return runner_storage_enter(active, literal, cancelled, pending)
}

fn runner_cancel_before_commit(before bool, during bool, stopped bool, drained bool, same bool,
	authorized bool) int
	ensures
		!before || result == 2
		!during || result == 2
		(result == 1) == (!before && !during && stopped && drained && same && authorized)
{
	admitted := runner_storage_enter(true, true, before, 0)
	begun := runner_delete_ready(admitted && authorized, stopped, drained, same, during, false)
	return runner_file_wait(true, begun)
}

fn runner_cancel_after_commit(allowed bool, stopped bool, drained bool, same bool, cancel bool) bool
	ensures
		result == (allowed && stopped && drained && same)
		!result || (stopped && drained)
{
	begun := runner_delete_ready(allowed, stopped, drained, same, false, false)
	wait := runner_file_wait(cancel, begun)
	return begun && wait != 2
}

fn runner_cannot_delete_twice(success bool, cancel bool) bool
	ensures
		!result
{
	begun := runner_delete_ready(true, true, true, true, false, false)
	return runner_delete_ready(true, true, success, true, cancel, begun)
}
