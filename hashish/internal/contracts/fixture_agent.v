module contracts

// 1 publish to this worker, 2 retain for the replacement. A denied
// session cannot be revived by a settings update reaching it late.
pub fn fixture_agent_publish(active bool, owner bool, following bool, ended bool, stopped bool,
	current int, expected int) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == (active && owner && following && !stopped && current >= 0 &&
			current < 2147483647 && current == expected)
		result != 1 || !ended
		result != 2 || ended
{
	if !active || !owner || !following || stopped || current < 0 || current >= 2147483647
		|| current != expected { return 0 }
	return if ended { 2 } else { 1 }
}

// A worker grant and a conversation allowlist can only narrow each other.
pub fn fixture_agent_offer(known bool, ended bool, archived bool, provider bool, listed bool,
	required bool, held bool, granted bool) bool
	ensures
		result == (known && !ended && !archived && provider && listed &&
			(!required || (held && granted)))
		!result || (!ended && !archived && listed)
		!result || !required || (held && granted)
{
	if !known || ended || archived || !provider || !listed { return false }
	return !required || (held && granted)
}

// The predicate runs outside locks. Never return its stale snapshot after
// a concurrent update, worker replacement or case cancellation.
// 0 interrupted, 1 keep following, 2 deliver.
pub fn fixture_held_answer(active bool, same_worker bool, cancelled bool, same_version bool,
	found bool, matches bool) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == (active && same_worker && !cancelled)
		(result == 2) == (active && same_worker && !cancelled && same_version && found && matches)
{
	if !active || !same_worker || cancelled { return 0 }
	if same_version && found && matches { return 2 }
	return 1
}

// A partial edit cannot supply missing settings or restore a now closed
// session. Only a full replacement can prepare the next worker.
pub fn fixture_agent_edit(mode int, known bool, valid bool) bool
	ensures
		result == (mode == 1 && known && valid)
		!result || (known && mode != 2)
{
	return mode == 1 && known && valid
}
