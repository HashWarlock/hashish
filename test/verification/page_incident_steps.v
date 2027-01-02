module contracts

// A call admitted on the old edition is rechecked at commit time.
// A promotion changes attribution, not write access.
fn incident_after_lookup(person bool, signed bool, exists bool, active bool, same bool) bool
	ensures
		result == (person && signed && exists && active && same)
		!result || active
		!result || same
{
	if !page_incident_authorized(person, signed, exists, true) { return false }
	return page_incident_authorized(person, active, exists, same)
}

// The next call after the last admitted one cannot consume another
// slot until a whole minute elapses. Count items lost, not their hits.
fn incident_after_sixty(elapsed i64, reports int, counts int) int
	ensures
		result >= 0 && result <= 120
		elapsed < 60000 || result == 0
		elapsed >= 60000 || reports < 0 || reports > 20 || counts < 0 || counts > 100 || result == reports + counts
{
	last := page_incident_quota(59, 59999)
	next := page_incident_quota(last, elapsed)
	return page_incident_lost(next > 0, reports, counts)
}

// A dropped count and the newest rejected items cannot roll over
// the exact integer range or erase an earlier drop.
fn incident_loss_total(prior i64, dropped i64, reports int, counts int) i64
	ensures
		result >= 0 && result <= 9007199254740991
		prior < 0 || prior > 9007199254740991 || result >= prior
		dropped < 9007199254740991 || prior < 0 || result == 9007199254740991
{
	extra := page_incident_lost(false, reports, counts)
	return page_incident_sum(prior, page_incident_sum(dropped, extra))
}
