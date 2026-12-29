module contracts

// After a malformed first response the real one is still deliverable.
// A denial, success or cancellation all leave zero chances for replay.
fn oauth_second_response(kind int, origin bool, path bool, cancelled bool) int
	ensures
		(result == 2) == (!cancelled && (kind < 1 || kind > 2 || !origin || !path))
		result == 0 || result == 2
{
	first := oauth_claim(kind, !cancelled, true, origin, path)
	retired := oauth_retire(first != 0 || cancelled, 1, 1)
	second := oauth_response(true, true, true, true, true, true, false, true)
	return oauth_claim(second, !cancelled, !retired, true, true)
}

fn oauth_replaced_attempt(old i64, current i64) bool
	ensures
		result == (current > 0 && old != current)
{
	registered := oauth_register(true, false, false, 0, current > 0)
	removed := oauth_retire(registered == 2, old, current)
	return oauth_claim(2, registered == 2, !removed, true, true) == 2
}
