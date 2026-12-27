module contracts

// A single ordered argument stream per authorized catalog round. Count
// frames separately from public assistant text and from completed reads.
pub fn argument_delta(approved bool, same bool, seen int, sequence int, used int, added int) bool
	ensures
		result == (approved && same && seen >= 0 && seen < 300 && sequence == seen
			&& used >= 0 && used < 4096 && added >= 1 && added <= 4096 - used)
		!result || (seen + 1 <= 300 && used + added <= 4096)
		!result || sequence >= 0
{
	return approved && same && seen >= 0 && seen < 300 && sequence == seen
		&& used >= 0 && used < 4096 && added > 0 && added <= 4096 - used
}

// A timer can coalesce frames. Every newly observed piece contributes
// at least one byte and a continuation must extend the stored prefix.
pub fn argument_checkpoint(current bool, extends_previous bool, prior int, count int, before int,
	after int) bool
	ensures
		result == (current && extends_previous && prior >= 0 && prior < count && count <= 300
			&& before >= prior && before < after && after <= 4096
			&& (prior == 0) == (before == 0) && after - before >= count - prior)
		!result || (count > 0 && after >= count && after <= 4096)
{
	if !current || !extends_previous || prior < 0 || count <= prior || count > 300
		|| before < prior || after <= before || after > 4096 || (prior == 0) != (before == 0) {
		return false
	}
	return after - before >= count - prior
}

// A complete reply must still go through the normal proposal validator.
// A partial argument object alone can never authorize a tool invocation.
pub fn argument_final(started bool, proposal bool, bound bool, identical bool, complete bool) bool
	ensures
		result == (!started || (proposal && bound && identical && complete))
		!result || !started || (proposal && complete)
{
	if !started { return true }
	return proposal && bound && identical && complete
}

// Move the last committed snapshot to one private interruption record.
// A finished proposal replaces it. An update remains live.
pub fn argument_archive(present bool, interrupted bool, accepted bool) bool
	ensures
		result == (present && interrupted && !accepted)
		!result || !accepted
{
	return present && interrupted && !accepted
}
