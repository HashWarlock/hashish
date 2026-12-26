module contracts

// One successful file action moves exactly one position towards the
// marker. A failed action at any position cannot release a receipt.
fn journal_one_step(total int, appended int, flushed int, names bool, marker bool, synced bool, failed bool) (before int, after int)
	requires
		total >= 0 && total <= 255 && appended >= 0 && appended <= total && flushed >= 0 && flushed <= appended
	ensures
		!failed || after == 0
		before > 0 || after == 0
		before != 6 || after == 0
		failed || before == 0 || before == 6 || (after >= before && after <= before + 1)
		after != 6 || (before == 5 && flushed == total && marker && names && !failed)
{
	step := journal_phase(total, appended, flushed, names, marker, synced, false)
	if step == 1 { return step, journal_phase(total, appended + 1, flushed, names, marker, synced, failed) }
	if step == 2 { return step, journal_phase(total, appended, flushed + 1, names, marker, synced, failed) }
	if step == 3 { return step, journal_phase(total, appended, flushed, true, marker, synced, failed) }
	if step == 4 { return step, journal_phase(total, appended, flushed, names, true, synced, failed) }
	if step == 5 { return step, journal_phase(total, appended, flushed, names, marker, true, failed) }
	return step, 0
}

fn journal_acknowledgement(total int, flushed int, names bool, marker bool, synced bool, failed bool, base i64, stored int, index int) i64
	requires
		total >= 0 && total <= 255 && flushed >= 0 && flushed <= total
		base >= 0 && stored >= 1 && stored <= 64 && base <= 9007199254740991 - i64(stored)
	ensures
		(result > 0) == (!failed && names && marker && synced && flushed == total && index >= 0 && index < stored)
		result == 0 || (result > base && result <= base + i64(stored))
{
	phase := journal_phase(total, total, flushed, names, marker, synced, failed)
	return journal_receipt(phase, base, stored, index)
}

fn journal_late_cleanup(confirmed i64, later i64, failed bool, closed bool) bool
	requires
		confirmed >= 0 && later >= confirmed && later <= 9007199254740991
	ensures
		result == (later == confirmed && !failed && !closed)
{
	usable := journal_access(closed, failed, true, true)
	return journal_reclaim(usable, true, later, confirmed, true)
}
