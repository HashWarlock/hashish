module contracts

// The target is a literal, host-approved loopback port. An arbitrary
// request can only reference a route the signed-in owner already opened.
pub fn port_openable(owner bool, approved bool, live bool, port int, name_units int, printable bool) bool
	ensures
		result == (owner && approved && live && port >= 1 && port <= 65535
			&& name_units >= 0 && name_units <= 40 && printable)
		!result || (owner && approved && live)
		!result || (port > 0 && port < 65536 && name_units <= 40)
{
	return owner && approved && live && port >= 1 && port <= 65535
		&& name_units >= 0 && name_units <= 40 && printable
}

// A reused port keeps its route only for the same live grant.
pub fn port_change(existing bool, live bool, same bool, closed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == closed
		(result == 1) == (!closed && existing && live && same)
		(result == 2) == (!closed && (!existing || !live || !same))
{
	if closed { return 0 }
	if existing && live && same { return 1 }
	return 2
}

// Reapply after asynchronous I/O. A close or replacement invalidates
// outstanding responses, including a close followed by a fresh open.
pub fn port_deliver(owner bool, get bool, same bool, grant bool, closed bool, valid bool) bool
	ensures
		result == (owner && get && same && grant && !closed && valid)
		!result || (owner && grant && same)
		(same && !closed && valid) || !result
{
	return owner && get && same && grant && !closed && valid
}

pub fn port_response(header int, body int, elapsed_ms i64) bool
	ensures
		result == (header > 0 && header <= 8192 && body >= 0 && body <= 262144
			&& elapsed_ms >= 0 && elapsed_ms < 3000)
		!result || (header + body <= 270336 && header + body > 0)
{
	return header > 0 && header <= 8192 && body >= 0 && body <= 262144
		&& elapsed_ms >= 0 && elapsed_ms < 3000
}
