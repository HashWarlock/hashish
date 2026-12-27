module contracts

// A failed or stale writer leaves the last durable prefix untouched.
pub fn commit_argument_prefix(owner bool, running bool, current bool, live bool, extends_prior bool,
	prior int, count int, before int, after int, committed bool) int
	ensures
		result == before || result == after
		result == before || (result > before && result <= 4096 && count > prior && count <= 300)
		result == before || (owner && running && current && live && committed && extends_prior)
{
	fence := durable_settle(owner, running, current, live)
	if argument_checkpoint(fence, extends_prior, prior, count, before, after) && committed {
		return after
	}
	return before
}

// Once the interruption wins, a repeated delivery cannot create a
// second private record. A final tool proposal is mutually exclusive.
pub fn settle_argument_prefix(present bool, interrupted bool, proposal bool, bound bool,
	same bool, complete bool, committed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (present && committed && !interrupted && proposal && bound && same && complete)
		(result == 2) == (present && committed && interrupted)
{
	if !present || !committed { return 0 }
	accepted := !interrupted && argument_final(true, proposal, bound, same, complete)
	if accepted { return 1 }
	moved := argument_archive(present, interrupted, accepted)
	replay := argument_archive(present && !moved, interrupted, accepted)
	if moved && !replay { return 2 }
	return 0
}
