module contracts

// A marker has a positive sequence. A sidecar can have more than one
// record for that marker, in strictly increasing ordinal order.
pub fn jsonl_follows(previous_seq i64, previous_ordinal i64, seq i64, ordinal i64, sidecar bool) bool
	ensures
		result == (seq > 0 && ordinal >= 0 && (seq > previous_seq || (sidecar && seq == previous_seq && ordinal > previous_ordinal)))
{
	if seq <= 0 || ordinal < 0 || seq < previous_seq { return false }
	if seq == previous_seq { return sidecar && ordinal > previous_ordinal }
	return true
}

// A task whose final record is terminal no longer needs its earlier
// payload. Only current-only documents permit discarding old versions.
pub fn jsonl_reclaimed(task bool, terminal bool, current_only bool, retired bool, older bool) bool
	ensures
		result == ((task && terminal) || (!task && current_only && (retired || older)))
{
	if task { return terminal }
	return current_only && (retired || older)
}

// Missing optional payloads are allowed. A present payload must match
// exactly and can be confirmed only once, even after reclamation.
pub fn jsonl_confirmation(present bool, matched bool, seen bool, optional bool) bool
	ensures
		result == (!seen && ((present && matched) || (!present && optional)))
{
	if seen { return false }
	if present { return matched }
	return optional
}

// Unconfirmed records may occur only in the suffix. 0 corrupt, 1 trim,
// 2 reclaim, 3 keep.
pub fn jsonl_record_action(confirmed bool, tail bool, reclaimed bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (confirmed && tail)
		(result == 1) == !confirmed
		(result == 2) == (confirmed && !tail && reclaimed)
		(result == 3) == (confirmed && !tail && !reclaimed)
{
	if !confirmed { return 1 }
	if tail { return 0 }
	if reclaimed { return 2 }
	return 3
}
