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

// A sidecar lookup uses the exact filename, sequence and ordinal from
// the marker. A delta or an older base cannot move the recovery cut.
pub fn jsonl_new_base(current_only bool, document bool, matches bool, base bool,
	previous_seq i64, previous_ordinal i64, seq i64, ordinal i64) bool
	ensures
		result == (current_only && document && matches && base && seq > 0 && ordinal >= 0
			&& (seq > previous_seq || (seq == previous_seq && ordinal > previous_ordinal)))
{
	if !current_only || !document || !matches || !base { return false }
	return jsonl_follows(previous_seq, previous_ordinal, seq, ordinal, true)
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

// Each complete record updates one contiguous byte window. A reclaimed
// prefix cannot eat a retained record, and an unconfirmed suffix cannot
// hide a later commit. -1 means no retained record has been seen yet.
// 0 corrupt, 1 trim, 2 reclaim, 3 keep.
pub fn jsonl_record_action(confirmed bool, tail bool, reclaimed bool, first int,
	end int, start int) (action int, lower int, upper int)
	ensures
		action >= 0 && action <= 3
		(action == 0) == (first < -1 || end < 0 || start < 0 || first >= end
			|| (tail && start < end) || (!tail && (start >= end || start <= first))
			|| (confirmed && (tail || (reclaimed && first >= 0))))
		(action == 1) == (action != 0 && !confirmed)
		(action == 2) == (action != 0 && confirmed && reclaimed)
		(action == 3) == (action != 0 && confirmed && !reclaimed)
		(action == 3 && first == -1 && lower == start) || ((action != 3 || first != -1) && lower == first)
		(action == 1 && !tail && upper == start) || ((action != 1 || tail) && upper == end)
		action == 0 || (lower >= -1 && lower < upper && upper <= end && upper >= 0)
{
	if first < -1 || end < 0 || first >= end || start < 0 { return 0, first, end }
	if tail {
		if confirmed || start < end { return 0, first, end }
		return 1, first, end
	}
	if start >= end || start <= first { return 0, first, end }
	if !confirmed { return 1, first, start }
	if reclaimed {
		if first >= 0 { return 0, first, end }
		return 2, first, end
	}
	if first < 0 { return 3, start, end }
	return 3, first, end
}
