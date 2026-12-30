module contracts

fn keyed_queued_never_runs(position int, depth int, live bool, cancelled bool, present bool) bool
	ensures
		!result || (position == 0 && depth > 0 && live && !cancelled && !present)
{
	own := keyed_claim(live, cancelled, position, depth) == 1
	return keyed_action(own, present, false, false, false) == 4
}

fn keyed_retiring_blocks_reuse(exists bool, busy bool, pending bool, archived bool) bool
	ensures
		result == (!exists && !busy && !pending && !archived)
{
	return keyed_action(true, exists, archived, pending, busy) == 4
}

fn keyed_recovery_retry(worker bool, success bool) int
	ensures
		result == 4 || result == 5
		(result == 4) == (worker && success)
{
	acted := keyed_cleanup(true, true, worker, false, false, false)
	return keyed_action(true, false, false, !(acted && success), false)
}

fn keyed_cancelled_front(depth int, cancelled bool) bool
	ensures
		result == (depth > 1 && cancelled)
{
	abandon := keyed_claim(true, cancelled, 0, depth) == 0
	return abandon && keyed_handoff(0, depth)
}

fn keyed_retry_after_sweep(archived bool, removed bool, deleted bool) int
	ensures
		!removed || !deleted || result == 4
		!removed || deleted || result == 3
		removed || !archived || result == 2
		removed || archived || result == 1
{
	return keyed_action(true, !removed, !removed && archived, removed && !deleted, removed && !deleted)
}

fn keyed_commit_after_prepare(owner bool, stopped bool, changed bool, restored bool, present bool, cancelled bool) bool
	ensures
		result == (owner && !stopped && !changed && !restored && !present && !cancelled)
{
	begin := keyed_action(owner, false, false, false, false) == 4
	return begin && keyed_commit(owner, !stopped, !changed, !restored, true, !present, true, cancelled)
}

fn keyed_await_previous_notice(notice bool, worker bool) bool
	ensures
		result == (worker && !notice)
{
	return keyed_cleanup(true, true, worker, false, false, notice)
}

fn keyed_identity_cannot_cross_boundary(caller bool, request bool, tagged bool) bool
	ensures
		result == (!caller && !request && tagged)
{
	return keyed_identity(false, true, tagged, !caller, request)
}

fn keyed_repeated_live_claim(depth int, ready bool, busy bool) int
	ensures
		result == 0 || result == 1
		(result == 1) == (depth > 0 && ready)
{
	allowed := keyed_claim(ready, false, 0, depth) == 1
	return keyed_action(allowed, true, false, false, busy)
}

fn creation_restrict_at_commit(first bool, second bool, denied bool, changed bool) bool
	ensures
		result == (first && second && !denied && !changed)
{
	before := creation_run_allowed(0, true, true, false, true, first)
	after := creation_run_allowed(0, true, true, denied, true, second)
	return before && after && keyed_commit(true, true, !changed, true, true, true, true, false)
}

fn creation_caller_cannot_place(supplied bool, valid bool) int
	ensures
		!supplied || result == 0
		supplied || result == 2
{
	return creation_prepared(true, supplied, false, valid)
}

fn creation_url_block_overrides(origin bool, names int, prefix int, common int, allowed bool) bool
	ensures
		!result || allowed
		!origin || prefix < 0 || names < prefix || common != prefix || !result
{
	denied := creation_url_match(origin, names, prefix, common)
	return creation_run_allowed(0, true, true, denied, true, allowed)
}

fn creation_lock_without_declaration(locked bool, listed bool, wire bool) bool
	ensures
		result == (!listed && (!locked || !wire))
{
	limit := if listed {
		3
	} else if locked {
		4
	} else {
		0
	}
	return creation_run_allowed(limit, !wire, true, false, false, false)
}
