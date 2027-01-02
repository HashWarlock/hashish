module contracts

// Neither another server nor a restarted one accepts yesterday's token.
// Reusing the same port does not change the decision.
fn fixture_transport_reopen(old bool, same_port bool) bool
	ensures
		result == (!old && same_port)
{
	login := fixture_identity(true, true, true, !old)
	upgrade := fixture_http(true, same_port, login, false, true)
	return fixture_dispatch(upgrade == 101, same_port, true, true, 1, 1, 0)
}

fn fixture_transport_revoked(before bool, at_call bool, at_return bool, ended bool,
	sequence i64) bool
	ensures
		result == (before && at_call && at_return && !ended && sequence == 1)
{
	open := fixture_http(true, before, true, false, true)
	call := fixture_dispatch(open == 101, at_call, true, true, sequence, 1, 0)
	return call && fixture_release(!ended, at_return, !ended, 1024)
}

fn fixture_transport_after_poll(sequence int, bytes int, fragmented bool, active bool,
	authorized bool, identity bool) bool
	ensures
		result == (sequence > 0 && bytes == 0 && !fragmented && active && authorized && identity)
{
	if !fixture_poll(sequence, bytes, fragmented) { return false }
	return fixture_release(active, authorized, identity, 1)
}
