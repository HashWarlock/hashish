module contracts

// A successful probe cannot replace the second decision after auth.
pub fn warm_dispatch_step(held bool, bound bool, permitted bool, eligible bool,
	before i64, after i64, entry i64, delay i64, ttl i64, end i64) bool
	ensures
		result
{
	probe := warm_dispatch_time(before, entry, delay, ttl, end)
	fresh := warm_dispatch_time(after, entry, delay, ttl, end)
	sent := warm_allowed(probe, held, bound, permitted, after >= before, fresh, eligible)
	return !sent || (held && bound && permitted && eligible && before <= after
		&& after >= entry + delay && after < end && after < entry + ttl)
}

// Once settled, neither a copied callback nor a new grant can record
// the same response again. A cancelled attempt can only record spend.
pub fn warm_settle_step(sent bool, same bool, current bool, success bool) bool
	ensures
		result
{
	first := warm_reply(sent, false, same, current, success)
	second := warm_reply(sent, true, true, true, true)
	return second == 0 && ((first > 0) == (sent && same))
		&& (!sent || !same || current || first == 1)
		&& (first != 2 || (current && success))
}

// An ended run stays idle even after the next turn has already started.
pub fn warm_end_step(top bool, generating bool, compacting bool, next bool) bool
	ensures
		result
{
	stopped := warm_phase(top, true, false, generating, compacting)
	later := warm_phase(top, true, next, generating, compacting)
	return stopped == later && later != 1 && (top || later == 0)
}
