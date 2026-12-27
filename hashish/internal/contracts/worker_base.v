module contracts

// A base owns an executable across multiple launch addresses. Refuse new
// children after close. Release the last reference only after reaping.
pub fn worker_base_count(live int, closed bool, launch bool) int
	ensures
		(result >= 0) == (live >= 0 && live <= 256 &&
			((launch && !closed && live < 256) || (!launch && live > 0)))
		result == -1 || (result >= 0 && result <= 256 && ((launch && result == live + 1) ||
			(!launch && result == live - 1)))
{
	if live < 0 || live > 256 { return -1 }
	if !launch && live > 0 { return live - 1 }
	if launch && !closed && live < 256 { return live + 1 }
	return -1
}

// Fail closed on an untrusted path. Regenerate a missing stage from the
// retained bytes only with no users. Never fall back to a new installation.
// 0 refuse, 1 materialize, 2 require the previously written image.
pub fn worker_base_stage(live int, trusted bool, present bool) int
	ensures
		(result == 0) == (!trusted || live < 0 || live >= 256 || (!present && live != 0))
		(result == 1) == (trusted && live == 0 && !present)
		(result == 2) == (trusted && live >= 0 && live < 256 && present)
		result >= 0 && result <= 2
{
	if !trusted || live < 0 || live >= 256 { return 0 }
	if present { return 2 }
	if live != 0 { return 0 }
	return 1
}

pub fn worker_base_cleanup(live int, closed bool, staged bool) bool
	ensures
		result == (closed && live == 0 && staged)
{
	return live == 0 && staged && closed
}
