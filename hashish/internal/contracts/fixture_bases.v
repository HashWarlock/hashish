module contracts

// A source reader is available only on a live test server. An installed
// build or a statically linked fixture has no mutable base to inspect.
pub fn fixture_base_scan(server bool, live bool, busy bool, installed bool, reader bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!server || !live || busy)
		(result == 1) == (server && live && !busy && (installed || !reader))
		(result == 2) == (server && live && !busy && !installed && reader)
{
	if !server || !live || busy { return 0 }
	if installed || !reader { return 1 }
	return 2
}

// 0 refuses the observation, 1 records the first successful read,
// 2 keeps the original record, 3 requires restarting the test server.
pub fn fixture_base_observe(live bool, valid bool, recorded bool, same bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!live || !valid)
		(result == 1) == (live && valid && !recorded)
		(result == 2) == (live && valid && recorded && same)
		(result == 3) == (live && valid && recorded && !same)
{
	if !live || !valid { return 0 }
	if !recorded { return 1 }
	return if same { 2 } else { 3 }
}

// The base comparison may only narrow a worker edit that already passed
// the registry, generation and batch checks.
pub fn fixture_base_publish(next int, active bool, changed int) bool
	ensures
		result == (next > 0 && active && changed == 0)
		next > 0 || !result
		changed == 0 || !result
{
	return next > 0 && active && changed == 0
}
