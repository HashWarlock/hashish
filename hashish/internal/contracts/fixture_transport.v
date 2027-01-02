module contracts

// Only explicitly started test servers can attach a single listener.
pub fn fixture_listen(server bool, live bool, vacant bool, loopback bool) bool
	ensures
		result == (server && live && vacant && loopback)
		loopback || !result
{
	return server && live && vacant && loopback
}

// 200 signed HTTP probe, 101 upgrade. No permission falls through to
// a plugin command, even on a configured host.
pub fn fixture_http(open bool, admitted bool, identity bool, probe bool, upgrade bool) int
	ensures
		(result == 101) == (open && admitted && identity && !probe && upgrade)
		(result == 200) == (open && admitted && identity && probe && !upgrade)
		(result == 403) == (!open || !admitted)
		(result == 401) == (open && admitted && !identity)
		(result == 400) == (open && admitted && identity && probe == upgrade)
{
	if !open || !admitted { return 403 }
	if !identity { return 401 }
	if probe == upgrade { return 400 }
	return if probe { 200 } else { 101 }
}

// A call belongs to one authenticated socket. It cannot carry a second
// origin, a different object, a reused sequence or an old-work flag.
pub fn fixture_dispatch(authenticated bool, admitted bool, plain bool, target bool,
	sequence i64, expected int, method i64) bool
	ensures
		result == (authenticated && admitted && plain && target && expected >= 1 && expected <= 256
			&& sequence == expected && method >= 0 && method <= 3)
		!result || (sequence >= 1 && sequence <= 256 && sequence == expected)
		!result || (authenticated && admitted && plain && target)
{
	if !authenticated || !admitted || !plain || !target { return false }
	if expected < 1 || expected > 256 || expected != sequence { return false }
	return method >= 0 && method <= 3
}

pub fn fixture_release(open bool, admitted bool, identity bool, bytes int) bool
	ensures
		result == (open && admitted && identity && bytes > 0 && bytes <= 16384)
		!result || (open && admitted && identity)
{
	return open && admitted && identity && bytes > 0 && bytes <= 16384
}

// Only an established connection between complete messages may poll for
// server pushes. A partial frame or fragmented message must finish.
pub fn fixture_poll(sequence int, buffered int, fragmented bool) bool
	ensures
		result == (sequence > 0 && buffered == 0 && !fragmented)
		!result || (sequence > 0 && !fragmented)
{
	return sequence > 0 && buffered == 0 && !fragmented
}
