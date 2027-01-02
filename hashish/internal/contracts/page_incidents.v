module contracts

// Signed people may send diagnostic data without read access. Neither
// a stale identity nor a mapping from an older edition can publish it.
pub fn page_incident_authorized(person bool, signed bool, current bool, same_edition bool) bool
	ensures
		result == (person && signed && current && same_edition)
		!result || (person && signed)
		!result || (current && same_edition)
{
	return person && signed && current && same_edition
}

// 0 means reject for this window. Return the next count otherwise.
// Clock rollback never creates a fresh allowance.
pub fn page_incident_quota(reports int, elapsed i64) int
	ensures
		result >= 0 && result <= 60
		(result == 0) == (reports < 0 || reports > 60 || (reports == 60 && elapsed < 60000))
		reports < 0 || reports > 60 || elapsed < 60000 || result == 1
		reports < 0 || reports >= 60 || elapsed >= 60000 || result == reports + 1
{
	if reports < 0 || reports > 60 { return 0 }
	if elapsed >= 60000 { return 1 }
	if reports == 60 { return 0 }
	return reports + 1
}

// Normalize to exact JSON integers. Saturate counters, never roll over.
pub fn page_incident_sum(prior i64, added i64) i64
	ensures
		result >= 0 && result <= 9007199254740991
		prior < 0 || added < 0 || (prior < 9007199254740991 && added < 9007199254740991) || result == 9007199254740991
		prior < 0 || prior > 9007199254740991 || added < 0 || result >= prior
		prior < 0 || prior > 9007199254740991 || added < 0 || added > 9007199254740991 - prior || result == prior + added
		prior < 0 || prior > 9007199254740991 || added <= 9007199254740991 - prior || result == 9007199254740991
{
	if prior < 0 || added < 0 { return 0 }
	if prior >= 9007199254740991 || added > 9007199254740991 - prior { return 9007199254740991 }
	return prior + added
}

pub fn page_incident_lost(accepted bool, reports int, counts int) int
	ensures
		result >= 0 && result <= 120
		!accepted || result == 0
		accepted || reports < 0 || reports > 20 || counts < 0 || counts > 100 || result == reports + counts
{
	if accepted || reports < 0 || reports > 20 || counts < 0 || counts > 100 { return 0 }
	return reports + counts
}

pub fn page_incident_keep(newer int, updated bool) bool
	ensures
		result == (!updated && newer >= 0 && newer < 20)
		!result || !updated
		!result || newer < 20
{
	return !updated && newer >= 0 && newer < 20
}

pub fn page_incident_track(known bool, size int) bool
	ensures
		result == (!known && size >= 0 && size < 100)
		!result || size + 1 <= 100
{
	return !known && size >= 0 && size < 100
}
