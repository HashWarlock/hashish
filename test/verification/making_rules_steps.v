module contracts

fn making_participant(rank int, worker bool) int
	ensures
		rank != 2 || result == 0
		(result == 0) == (rank >= 2 && rank <= 4)
{
	return making_reason(creation_refusal(0, 1, worker, rank, 2, true, false, false, true, false, false), 2, true)
}

fn making_hidden_rank(worker bool, rank int, occupied bool) int
	ensures
		!worker || rank < 1 || rank > 4 || result == 6
		worker || rank < 1 || rank > 2 || result == 14
{
	return making_reason(creation_refusal(0, 2, worker, rank, 3, true, false, false, true, true, occupied), 3, true)
}

fn making_no_agent_tick(rank int, people bool) int
	ensures
		result != 0
		result < 12
{
	audience := if people { 2 } else { 1 }
	return making_reason(creation_refusal(0, audience, true, rank, 3, false, false, false, true, false, false), 3, true)
}

fn making_stale_menu(was_free bool, now_free bool, unchanged bool) bool
	ensures
		!result || (unchanged && was_free && now_free)
{
	offer := creation_refusal(0, 1, false, 3, 3, true, false, false, true, true, !was_free)
	commit := making_location(false, false, true, !now_free, false)
	return creation_turn(offer == 0 && commit == 0, true, unchanged, false)
}

fn making_leaf_part(known bool, declared_container bool, duplicate bool) bool
	ensures
		!result
{
	holds := making_container(known, declared_container, true)
	return making_location(false, true, holds, duplicate, false) == 0
}

fn making_seed_stays(root bool, registered bool, part bool, outside bool) bool
	ensures
		!result
{
	return making_fixed(true, true, registered, part, root) && making_location(true, false, true, false, outside) == 0
}

fn making_preserve_group(held bool, permitted bool, fixed bool, below bool, holds bool) bool
	ensures
		!result || (!held || permitted)
		!result || !fixed
		!result || !below || holds
{
	return making_location(fixed, below, holds, false, held && !permitted) == 0
}

fn making_no_resurrection(single bool, quiet bool, show bool) bool
	ensures
		!result
{
	above := making_inherit(true, quiet, single, false, true, false)
	return making_inherit(above, false, single, false, true, show)
}

fn making_no_fallback(additive bool, shown bool) bool
	ensures
		result == (additive || shown)
{
	return making_inherit(true, false, !additive, true, shown, true)
}

fn making_restore_private(held bool, live bool, outside bool, elevated bool) int
	ensures
		!held || !live || !outside || result == 0
		!elevated || !live || !outside || result == 0
		result != 0 || (outside && live && (held || elevated))
{
	back := session_private(outside, live, held, elevated)
	closed := making_privacy(false, back, false) == 1
	return making_privacy(closed, back, true)
}

fn making_unset_stays_private(held bool, live bool, outside bool) int
	ensures
		!held || !live || !outside || result == 1
{
	back := session_private(outside, live, held, false)
	return making_privacy(making_privacy(false, back, false) == 1, false, false)
}
