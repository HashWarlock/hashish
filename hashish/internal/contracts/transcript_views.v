module contracts

// Four detail levels share one build per level. A focused note in the
// most compact view has a separate cache so it cannot replace Steps.
pub fn transcript_variant(detail int, reveal i64) int
	ensures
		result >= 0 && result <= 5
		(result == 0) == (detail < 1 || detail > 4 || reveal < 0)
		(result == 5) == (detail == 1 && reveal > 0)
		result == 0 || result == 5 || result == detail
{
	if detail < 1 || detail > 4 || reveal < 0 { return 0 }
	if detail == 1 && reveal > 0 { return 5 }
	return detail
}

// Generation IDs identify immutable inputs. Zero means no cards. A
// replacement registry, removal or session change always rebuilds.
pub fn transcript_build_hit(slot int, present bool, same_session bool, same_items bool, same_cards bool, same_target bool) bool
	ensures
		result == (slot > 0 && slot <= 5 && present && same_session && same_items && same_cards
			&& (slot != 5 || same_target))
		!result || (same_cards && same_session && same_items)
{
	if slot < 1 || slot > 5 || !present || !same_session || !same_items || !same_cards { return false }
	return slot != 5 || same_target
}

// A newly mounted page, prepend or gap replacement has no proven
// append boundary. Only answers strictly after the old tail start.
pub fn transcript_arrived(earlier int, at int, count int, answer bool) bool
	ensures
		result == (answer && earlier >= 0 && at > earlier && at < count)
		!result || (at > 0 && at < count)
{
	return answer && earlier >= 0 && at > earlier && at < count
}

// 0 leave a handle alone, 1 new streaming text, 2 present at opening.
pub fn transcript_reveal(kept bool, opened bool) int
	ensures
		(result == 0) == kept
		(result == 1) == (!kept && !opened)
		(result == 2) == (!kept && opened)
		result >= 0 && result <= 2
{
	if kept { return 0 }
	if opened { return 2 }
	return 1
}

// Notify followers on each key transition, even when a second active
// writer means the overall "any writing" flag does not change.
pub fn transcript_writing(active bool, writing bool) int
	ensures
		(result == 0) == (active == writing)
		(result == 1) == (!active && writing)
		(result == -1) == (active && !writing)
		result >= -1 && result <= 1
{
	if active == writing { return 0 }
	if writing { return 1 }
	return -1
}
