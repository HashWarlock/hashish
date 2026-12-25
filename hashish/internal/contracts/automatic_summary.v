module contracts

// The registry and the submitting user must opt in independently.
// The caller also checks the exact plan hash, model choice and grants.
pub fn automatic_summary_allowed(registered bool, consent bool, immediate bool, blocking bool,
	writable bool, reviewed bool) bool
	ensures
		result == (registered && consent && immediate && blocking && writable && reviewed)
{
	if !registered || !consent || !immediate { return false }
	return blocking && writable && reviewed
}

// A single blocking child may resume its parent once. Refuse to publish
// a note and prompt that would still exceed the authorized input budget.
pub fn automatic_summary_ready(revision int, previous int, through int, total int,
	history i64, planned i64, available i64) bool
	ensures
		result == (revision >= 1 && revision <= 2147483645 && previous >= 0
			&& previous < through && through < total && total < 2147483647
			&& available > 0 && available <= 10000000 && history > 0 && history <= available
			&& planned > 0 && planned <= available - history)
		!result || (revision + 2 > revision && through >= 1 && total > 1
			&& history + planned <= available)
{
	if revision < 1 || revision > 2147483645 || previous < 0 || previous >= through
		|| through >= total || total >= 2147483647 {
		return false
	}
	if available <= 0 || available > 10000000 || history <= 0 || history > available {
		return false
	}
	return planned > 0 && planned <= available - history
}
