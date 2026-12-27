module contracts

// A reviewed, named model must opt in before a private token can cross
// the worker boundary. Legacy workers use only the host request ID.
pub fn handle_route(enrolled bool, present bool, named bool, api_matches bool, model_matches bool) bool
	ensures
		result == ((!enrolled && !present)
			|| (enrolled && present && named && api_matches && model_matches))
		!result || (present == enrolled)
		!result || !present || (named && api_matches && model_matches)
{
	if !enrolled { return !present }
	return present && named && api_matches && model_matches
}

// A missing keychain item cannot fall back to a UUID-only poll. An
// expired provider token may not be disclosed on either control path.
pub fn handle_release(bound bool, approved bool, expires i64, now i64) bool
	ensures
		result == (bound && approved && now > 0 && now <= 9007199254740991
			&& (expires == 0 || (expires > now && expires <= 9007199254740991)))
		!result || (bound && approved)
		!result || expires == 0 || expires > now
{
	return bound && approved && now > 0 && now <= 9007199254740991
		&& (expires == 0 || (expires > now && expires <= 9007199254740991))
}

// A successful competing commit may still need the original token.
// Only the writer that replaced it, or the current delivery owner after
// acknowledgement, can retire a previously committed slot.
pub fn handle_retire(winner bool, replaced bool, queued bool, acknowledged bool) bool
	ensures
		result == (winner && replaced && (!queued || acknowledged))
		!result || (winner && replaced)
		!result || !queued || acknowledged
{
	return winner && replaced && (!queued || acknowledged)
}

// Private frames fit in the initial empty pipe on every supported OS.
pub fn handle_frame(approved bool, bytes int) bool
	ensures
		result == (approved && bytes >= 1 && bytes < 4096)
		!result || (bytes >= 1 && bytes + 1 <= 4096)
{
	return approved && bytes > 0 && bytes <= 4095
}

// After the first wait, a live job must retain the selected protocol.
// A saved token can never be attached to a task with no named model.
pub fn handle_transition(waiting bool, prior bool, staged bool, named bool) bool
	ensures
		result == ((!prior || waiting) && (!waiting || prior == staged) && (!staged || named))
		!result || !prior || (waiting && staged && named)
		!result || !waiting || prior == staged
{
	if prior && !waiting { return false }
	if waiting && prior != staged { return false }
	return !staged || named
}
