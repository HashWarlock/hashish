module main

// The pinned V WebAssembly backend rejects contract syntax. Verification
// strips the "// verify " prefix from contract lines only. The
// function bodies are shared by verification and browser builds.

// Count is the edited list length or, for a reply, the batch sent.
// A reply must belong to that request ID before the caller applies it.
// Return 0 to clear, 1 to mint an ID, 2 to keep editing with the same
// ID, or 3 to freeze the exact request for retry. Invalid input is -1.
pub fn review_batch(count int, changed int, sending int, confirmed int, refused int) int
// verify 	ensures
// verify 		result >= -1 && result <= 3
// verify 		(result == -1) == (count < 0 || count > 50 || changed < 0 || changed > 1
// verify 			|| sending < 0 || sending > 1 || confirmed < 0 || confirmed > 1
// verify 			|| refused < 0 || refused > 1 || (confirmed == 1 && refused == 1)
// verify 			|| (sending == 0 && (confirmed == 1 || refused == 1))
// verify 			|| (sending == 1 && (changed == 1 || count == 0)))
// verify 		result == -1 || ((result == 0) == (count == 0 || confirmed == 1))
// verify 		result == -1 || ((result == 1) == (count > 0 && changed == 1))
// verify 		result == -1 || ((result == 2) == (count > 0 && changed == 0 && (sending == 0 || refused == 1)))
// verify 		result == -1 || ((result == 3) == (sending == 1 && confirmed == 0 && refused == 0))
{
	flags := changed | sending | confirmed | refused
	if flags < 0 || flags > 1 || count < 0 || count > 50 { return -1 }
	if confirmed + refused > sending { return -1 }
	if sending == 1 {
		if count == 0 || changed == 1 { return -1 }
		if confirmed == 1 { return 0 }
		if refused == 1 { return 2 }
		return 3
	}
	if count == 0 { return 0 }
	if changed == 1 { return 1 }
	return 2
}

// Vroom reviews refer to saved file snapshots. A new room revision with
// identical bytes needs explicit consent. Changed bytes require a verified
// projection or a fresh selection. Unresolved sends keep their original ranges.
pub fn review_anchor(same_revision int, same_hash int, sending int) int
// verify 	ensures
// verify 		result >= -1 && result <= 3
// verify 		(result == -1) == (same_revision < 0 || same_revision > 1 || same_hash < 0
// verify 			|| same_hash > 1 || sending < 0 || sending > 1)
// verify 		result == -1 || ((result == 0) == (sending == 0 && same_hash == 1 && same_revision == 1))
// verify 		result == -1 || ((result == 1) == (sending == 0 && same_hash == 1 && same_revision == 0))
// verify 		result == -1 || ((result == 2) == (sending == 0 && same_hash == 0))
// verify 		result == -1 || ((result == 3) == (sending == 1))
{
	flags := same_revision | same_hash | sending
	if flags < 0 || flags > 1 { return -1 }
	if sending == 1 { return 3 }
	if same_hash == 0 { return 2 }
	if same_revision == 0 { return 1 }
	return 0
}

// The browser supplies an exact receipt and noninherited local entry,
// or zero for missing evidence. Only the immediate successor can settle
// this request. A different request there proves the slot was taken.
pub fn review_evidence(original int, head int, local_revision int, same_request int,
	same_document int, receipt int) int
// verify 	ensures
// verify 		result >= 0 && result <= 2
// verify 		(result == 1) == (original >= 1 && original < head && same_request >= 0
// verify 			&& same_request <= 1 && same_document >= 0 && same_document <= 1
// verify 			&& (receipt == original + 1 || (local_revision == original + 1
// verify 			&& same_request == 1 && same_document == 1)))
// verify 		(result == 2) == (original >= 1 && original < head && same_request == 0
// verify 			&& same_document >= 0 && same_document <= 1 && receipt != original + 1
// verify 			&& local_revision == original + 1)
{
	flags := same_request | same_document
	if flags < 0 || flags > 1 || original < 1 || original >= head { return 0 }
	next := original + 1
	if receipt == next { return 1 }
	if local_revision != next { return 0 }
	if same_request == 0 { return 2 }
	return same_document
}

// Measure from the end of the inserted span into the unchanged suffix.
// An offset strictly inside that suffix stays strictly inside it.
fn review_position(base int, distance int, _limit int) int
// verify 	requires
// verify 		base >= 0 && base <= 4096 && distance >= 0 && distance <= _limit && _limit <= 4096
// verify 		base + _limit <= 4096
// verify 	ensures
// verify 		result == base + distance
// verify 		result >= base && result <= 4096
// verify 		result <= base + _limit
// verify 		distance == 0 || result > base
// verify 		distance == _limit || result < base + _limit
{
	return base + distance
}

fn pack_review(start int, end int, gone int) int
// verify 	requires
// verify 		start >= 0 && end > start && end <= 4096 && gone >= 0 && gone <= 1
// verify 	ensures
// verify 		result > 0 && result < 67108864
// verify 		(result >= 33554432) == (gone == 1)
// verify 		((result >> 13) & 4095) == start
// verify 		(result & 8191) == end
{
	return (gone * 4096 + start) * 8192 + end
}

// Apply one saved replacement [left,right) to a nonempty UTF-16 range.
// An insertion follows its left neighbour, ahead of deleted IDs. If the
// last selected ID is gone, adding text at that edge is still inside.
// Carry this bit through all steps until the reviewer accepts a new range.
// Return -1 for invalid input, 0 for a deletion, or two packed offsets
// with bit 25 set when the right ID has been removed.
pub fn review_shift(start int, end int, left int, right int, inserted int, units int, gone int) int
// verify 	ensures
// verify 		result >= -1 && result < 67108864
// verify 		(result == -1) == (units < 1 || units > 4096 || start < 0 || end <= start || end > units
// verify 			|| left < 0 || left > right || right > units || inserted < 0 || inserted > 4096
// verify 			|| gone < 0 || gone > 1 || left + inserted + (units - right) > 4096)
// verify 		result == -1 || ((result == 0) == (left <= start && right >= end))
// verify 		result <= 0 || ((result >= 33554432) == (gone == 1 || (left < end && right >= end)))
// verify 		result <= 0 || ((result & 8191) > 0 && (result & 8191) <= left + inserted + (units - right))
// verify 		result <= 0 || (((result >> 13) & 4095) < (result & 8191))
// verify 		result <= 0 || right > start || ((result >> 13) & 4095) == left + inserted + (start - right)
// verify 		result <= 0 || left <= start || ((result >> 13) & 4095) == start
// verify 		result <= 0 || left > start || right <= start || ((result >> 13) & 4095) == left + inserted
// verify 		result <= 0 || right >= end || (result & 8191) == left + inserted + (end - right)
// verify 		result <= 0 || left >= end || right < end || (result & 8191) == left + inserted
// verify 		result <= 0 || left <= end || (result & 8191) == end
// verify 		result <= 0 || left != end || ((gone == 0 && (result & 8191) == end)
// verify 			|| (gone == 1 && (result & 8191) == end + inserted))
{
	if units < 1 || units > 4096 || start < 0 || end <= start || end > units
		|| left < 0 || left > right || right > units || inserted < 0 || inserted > 4096
		|| gone < 0 || gone > 1 || left + inserted + (units - right) > 4096 {
		return -1
	}
	if left <= start && right >= end { return 0 }
	base := left + inserted
	if right < end {
		target := review_position(base, end - right, units - right)
		if right <= start {
			first := review_position(base, start - right, end - right)
			return pack_review(first, target, gone)
		}
		if left <= start { return pack_review(base, target, gone) }
		return pack_review(start, target, gone)
	}
	if left < end || (left == end && gone == 1) {
		return pack_review(start, base, 1)
	}
	return pack_review(start, end, gone)
}

// Browser adapters supply -1 only for absent offsets. A deleted note
// must carry neither a range nor an old quote, including on recovery.
// Return 0 for invalid, 1 for a passage and 2 for a note without a quote.
pub fn review_note(start int, end int, quote_units int, deleted int) int
// verify 	ensures
// verify 		result >= 0 && result <= 2
// verify 		(result == 1) == (deleted == 0 && start >= 0 && start < end && end <= 4096
// verify 			&& quote_units > 0 && quote_units <= 2001)
// verify 		(result == 2) == (deleted == 1 && start == -1 && end == -1 && quote_units == 0)
{
	if deleted == 1 {
		// Both absent offsets have all bits set. Neither may be carried over.
		return 2 * int((~start | ~end | quote_units) == 0)
	}
	if (start | quote_units) < 0 || start >= end || end > 4096 { return 0 }
	if quote_units == 0 || quote_units > 2001 { return 0 }
	return int(deleted == 0)
}
