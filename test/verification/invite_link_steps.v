module contracts

// A second completion or a revoke between opening and spending cannot
// win the same one-use reservation.
fn link_two_spends(held bool, proof bool, same bool, revoked bool) bool
	ensures
		!result
{
	first := link_spend(proof, held, same)
	remaining := held && !first && !revoked
	return first && link_spend(proof, remaining, same)
}

fn link_retry(signing_in bool, maker bool, exists bool) int
	ensures
		result != 5 && result != 6
		(result == 4) == (!signing_in && maker && exists)
{
	if link_gate(true, 1, 1, true, true) != 2 { return 0 }
	mode := if signing_in { 2 } else { 1 }
	return link_decide(mode, maker, true, true, exists)
}

fn link_spent_revisit(same bool, current bool) bool
	ensures
		!result
{
	spent := link_spend(true, true, true)
	return link_visible(true, true, !spent, current, 1, 1) || link_gate(same, 1, 1, !spent, current) == 2
}

fn link_commit_change(matches bool, admin bool, manager bool, allowed bool, expiry i64,
	opened i64, instant i64, head int, revision int, active bool, found bool, cancelled bool) bool
	ensures
		!result || (admin && manager && matches && allowed)
		!result || (active && found && !cancelled && instant >= opened && instant < expiry)
		!result || (head == revision && revision >= 0 && revision < 2147483647)
{
	if link_gate(matches, 0, 1, false, opened < expiry) != 2 { return false }
	grant := link_check(admin, true, manager, allowed)
	signed := fixture_identity(true, active, true, found)
	return link_decide(2, grant, allowed, false, true) == 6
		&& link_turn(opened, instant, expiry, true, signed, grant)
		&& chord_commit(revision, head, 0, false) == 1
		&& people_publish(active, true, cancelled, revision, 6, 3)
}

fn link_keep_grant(prior int, offered int, owns bool) bool
	ensures
		!result || (prior < offered && owns)
{
	replaced := link_raise(prior, offered)
	return link_forget(owns, false, !replaced)
}

fn link_sweep_after_redeem(count int, expired bool, signed bool) bool
	ensures
		!result
{
	mode := if signed { 2 } else { 1 }
	choice := link_decide(mode, true, true, false, true)
	return choice >= 5 && link_sweep(expired, 1, count)
}
