module contracts

// Compose the decisions the browser uses before and after its IDB events.
fn idb_prefix_step(io_failed bool, writing bool) int
	ensures
		(result == 1) == (!io_failed && !writing)
		(result == 0) == (io_failed || writing)
{
	refused := idb_claim(2, 2, 0) == -1 && idb_refuse(true, writing, io_failed)
	return idb_receipts(refused, !refused, 1, 3)
}

fn idb_abort_step(prefix int, total int, done bool) int
	ensures
		result == 0
{
	return idb_receipts(done, true, prefix, total)
}

fn idb_copy_step(changed bool, historical bool, latest bool) bool
	ensures
		result == (!changed && (!historical || !latest))
{
	visible := idb_read(idb_current_only(true, latest), !historical, true) == 1
	return idb_document(true, false, false, changed) == 0
		&& idb_copy(visible, true, true, true, true, true)
}

fn idb_replace_step(retire bool) bool
	ensures
		result == retire
{
	active := 1 + idb_live_change(false, retire) + idb_live_change(true, false)
	return idb_unique(active)
}

fn idb_empty_lifetime_step(at i64) bool
	ensures
		!result
{
	return idb_live_change(true, true) != 0 || jsonl_document_alive(7, 7, at)
}

fn idb_inherited_cap_step(upper i64, parent i64, root i64) i64
	ensures
		result <= upper && result <= parent && result <= root
{
	return jsonl_parent_bound(jsonl_parent_bound(upper, parent), root)
}

fn idb_exhausted_step() bool
	ensures
		result
{
	watermark := memory_next_id(2, 9007199254740991)
	return idb_metadata(watermark, 1) && !memory_can_mint(false, watermark)
}

fn idb_reclaim_step(conversation bool, latest bool, retiring bool) int
	ensures
		(result == 0) == (conversation && !latest)
		(result == 1) == ((!conversation || latest) && !retiring)
		(result == 2) == ((!conversation || latest) && retiring)
{
	return idb_cleanup(idb_current_only(conversation, latest), true, retiring)
}
