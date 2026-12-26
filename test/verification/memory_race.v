module contracts

// Linearization boundary: both plans were prepared against base. Whichever
// caller wins, the other can no longer install its patch, even if its
// candidate was larger or equal to the winner's.
fn competing_memory_plans(base i64, first i64, second i64, choose_first bool) (installed i64, stale bool, repeated bool)
	requires
		base >= 0 && first > base && second > base
		first <= 9007199254740991 && second <= 9007199254740991
	ensures
		(choose_first && installed == first) || (!choose_first && installed == second)
		installed > base && installed <= 9007199254740991
		!stale && repeated
{
	winner := if choose_first { first } else { second }
	other := if choose_first { second } else { first }
	if !memory_can_apply(false, base, base, winner) { return base, false, false }
	return winner, memory_can_apply(false, winner, base, other), memory_can_replay(false, winner, winner)
}

// A later successful commit does not change a prior plan's receipt.
// Closing the store revokes both pending and completed plans.
fn memory_receipt_after_commit(receipt i64, next i64, closed bool) (echo i64, advance bool)
	requires
		receipt > 0 && next > receipt && next <= 9007199254740991
	ensures
		!advance
		(closed && echo == 0) || (!closed && echo == receipt)
		echo < next
{
	if !memory_can_apply(false, receipt, receipt, next) { return 0, true }
	value := if memory_can_replay(closed, next, receipt) { receipt } else { i64(0) }
	return value, memory_can_apply(closed, next, receipt, next)
}
