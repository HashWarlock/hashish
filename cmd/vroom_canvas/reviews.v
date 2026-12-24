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
// identical bytes needs explicit consent. Changed bytes require a fresh
// selection. An unresolved send always keeps its original coordinates.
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
