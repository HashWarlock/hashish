module contracts

// One two-document commit. A seal of a different attempt cannot cancel
// this one. A late seal cannot dislodge the owner between SQL and adoption.
fn document_race(early bool, late bool, own bool, committed bool) int
	ensures
		result == 0 || result == 2
		(result == 2) == (committed && !(early && own))
		!early || !own || result == 0
		!late || early || !committed || result == 2
{
	cut := document_cut(2, early && own)
	admitted := document_admit(2, !cut, early && own)
	phase := if admitted { 3 } else { 0 }
	release := document_cut(phase, late && own)
	return document_visible(phase, !release, committed, 2)
}

// A stale callback cannot take the successor's turn or publish its drafts.
fn document_successor(sealed bool, saved bool) (old int, next int)
	ensures
		old == 0
		next == 0 || next == 2
		(next == 2) == (saved && !sealed)
{
	old_cut := document_cut(1, true)
	stale := document_cut(1, !old_cut)
	admitted := document_admit(2, old_cut && !stale, sealed)
	phase := if admitted { 3 } else { 0 }
	return document_visible(3, !old_cut, saved, 2), document_visible(phase, !stale, saved, 2)
}
