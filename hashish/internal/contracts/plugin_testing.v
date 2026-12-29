module contracts

// 1 single server facet, 2 single worker, 3 multi-plugin test server.
// Only the last can issue synthetic identities and transfer storage.
pub fn fixture_runtime(kind int, session bool, idle int) int
	ensures
		result >= 0
		(result > 0) == (kind >= 1 && kind <= 3 && session == (kind == 2)
			&& (idle == -1 || idle > 0))
		result == 0 || idle == -1 || result == idle
		result == 0 || idle != -1 || kind == 3 || result == 300000
		result == 0 || idle != -1 || kind != 3 || result == 300
{
	if kind < 1 || kind > 3 || session != (kind == 2) { return 0 }
	if idle == -1 {
		if kind == 3 { return 300 }
		return 300000
	}
	if idle < 1 { return 0 }
	return idle
}

// 0 reject the entire setup, 1 omit a known builtin, 2 attach.
pub fn fixture_select(valid bool, builtin bool, omit bool, seen bool, count int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (valid && builtin && omit)
		(result == 2) == (valid && !omit && !seen && count >= 0 && count < 64)
		omit || !seen || result == 0
{
	if !valid { return 0 }
	if omit {
		if !builtin { return 0 }
		return 1
	}
	if seen || count < 0 || count >= 64 { return 0 }
	return 2
}

// A handover is permitted only once, after a clean stop. The old
// handle may close repeatedly without ever removing the new owner's data.
pub fn fixture_handoff(server bool, stopped bool, failed bool, handed bool,
	removed bool, same bool) bool
	ensures
		result == (server && stopped && !failed && !handed && !removed && same)
		!result || (stopped && same && !failed)
		!handed || !result
		!removed || !result
{
	if !server || !stopped || failed { return false }
	return !handed && !removed && same
}

// 0 refuse a replaced root, 1 already released, 2 remove only our root.
pub fn fixture_dispose(stopped bool, handed bool, removed bool, owned bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (handed || removed)
		(result == 2) == (stopped && !handed && !removed && owned)
		owned || result != 2
{
	if handed || removed { return 1 }
	if !stopped || !owned { return 0 }
	return 2
}

pub fn fixture_issue(server bool, active bool, known bool, count int) bool
	ensures
		result == (server && active && known && count >= 0 && count < 256)
		!result || (server && active)
{
	if !server || !active || !known { return false }
	return count >= 0 && count < 256
}

pub fn fixture_identity(server bool, active bool, bearer bool, found bool) bool
	ensures
		result == (server && active && bearer && found)
		active || !result
		found || !result
{
	if !server || !active { return false }
	return bearer && found
}

// Starting a worker may narrow a server's approved test plugin set.
// It cannot add a plugin or introduce a second copy of a tool.
pub fn fixture_worker(active bool, registered bool, repeated bool, permitted bool,
	count int) bool
	ensures
		result == (active && registered && !repeated && permitted && count >= 0 && count <= 32)
		!result || (active && registered && permitted)
		!repeated || !result
{
	if !active || !registered || repeated || !permitted { return false }
	return count >= 0 && count <= 32
}

// A scripted provider repeats its final answer. A driven harness waits
// for another explicit response when its queue runs out.
pub fn fixture_answer(cursor int, size int, repeat bool) int
	ensures
		result >= -1
		result == -1 || (result >= 0 && result < size && result <= cursor)
		(result == -1) == (cursor < 0 || size < 1 || size > 128 || (!repeat && cursor >= size))
		result < 0 || cursor >= size || result == cursor
		result < 0 || cursor < size || result == size - 1
{
	if cursor < 0 || size < 1 || size > 128 { return -1 }
	if cursor < size { return cursor }
	if !repeat { return -1 }
	return size - 1
}

pub fn fixture_calls(single bool, many bool, count int, valid bool) bool
	ensures
		result == (valid && single != many && count >= 1 && count <= 8 && (!single || count == 1))
		!result || (valid && count > 0 && count <= 8)
		!single || !result || count == 1
{
	if single == many || !valid || count < 1 || count > 8 { return false }
	return !single || count == 1
}

// 0 refuse, 1 return the settled submission, 2 perform a durable step.
pub fn fixture_drive(open bool, live bool, done bool, pending bool, steps int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (open && live && done)
		(result == 2) == (open && live && !done && pending && steps >= 0 && steps < 256)
		result == 0 || (open && live)
{
	if !open || !live { return 0 }
	if done { return 1 }
	if !pending || steps < 0 || steps >= 256 { return 0 }
	return 2
}

// Only committed model steps consume a response. Tool dispatch, errors
// and process interruption retain the current cursor.
pub fn fixture_consume(cursor int, size int, generated bool, committed bool) int
	ensures
		result >= -1 && result <= 128
		(result == -1) == (size < 0 || size > 128 || cursor < 0 || cursor > size)
		result < 0 || (result >= cursor && result <= size)
		result < 0 || ((result > cursor) == (generated && committed && cursor < size))
		result < 0 || result == cursor || result == cursor + 1
{
	if size < 0 || size > 128 || cursor < 0 || cursor > size { return -1 }
	if !generated || !committed || cursor == size { return cursor }
	return cursor + 1
}
