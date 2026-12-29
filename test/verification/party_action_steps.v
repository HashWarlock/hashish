module contracts

fn party_pending_worker(share bool, visible bool, current bool) bool
	ensures
		!result
{
	waiting := link_gate(true, 1, 1, true, current) != 0
	return party_revoke(share, true, true, true, waiting, visible)
}

fn party_revoked_owner(then bool, now bool, protected bool, provider bool) bool
	ensures
		!result || (then && now && !protected && !provider)
{
	start := party_forget(then, true, protected, provider)
	return start && party_forget(now, true, protected, provider)
}

fn party_workspace_turn(home int, through int, known bool, together bool, owner bool, intact bool) bool
	ensures
		!result || (home == 4 && through == 4 && known && intact && (owner || together))
{
	rank := item_rank(home, false, true, through)
	share := item_share(intact, false, through == 4, true, rank)
	return party_offer(share, known, owner, together, false)
}
