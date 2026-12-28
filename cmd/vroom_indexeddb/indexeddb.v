module main

// Browser Durable storage, pinned Pi storage/indexeddb.ts. The adapter
// handles IndexedDB requests. V decides whether to publish a batch, keep
// its accepted prefix or abort the transaction, including that prefix.

// 1 conversation, 2 entry, 3 task, 4 submission, 5 document. Zero means
// unclaimed. Only tasks and submissions can replace rows of the same type.
pub fn idb_claim(kind int, saved int, pending int) int
	ensures
		result >= -3 && result <= 0
		(result == -3) == (kind < 1 || kind > 5)
		(result == 0) == (kind >= 1 && kind <= 5
			&& (saved == 0 || (saved == kind && (kind == 3 || kind == 4)))
			&& (pending == 0 || (pending == kind && (kind == 3 || kind == 4))))
		result != -1 || saved != 0
		result != -2 || pending != 0
{
	if kind < 1 || kind > 5 { return -3 }
	replace := kind == 3 || kind == 4
	if saved != 0 && (!replace || saved != kind) { return -1 }
	if pending != 0 && (!replace || pending != kind) { return -2 }
	return 0
}

// A create, copy or change is one content command. Retirement may
// accompany it in either order, but neither may appear twice.
pub fn idb_command(content bool, retired bool, retire bool) bool
	ensures
		result == ((retire && !retired) || (!retire && !content))
{
	if retire { return !retired }
	return !content
}

pub fn idb_document(create bool, exists bool, retired bool, source_changed bool) int
	ensures
		result >= -3 && result <= 0
		(result == -3) == source_changed
		(result == -2) == (!source_changed && create == exists)
		(result == -1) == (!source_changed && create != exists && retired)
		(result == 0) == (!source_changed && create != exists && !retired)
{
	if source_changed { return -3 }
	if create == exists { return -2 }
	if retired { return -1 }
	return 0
}

pub fn idb_revision(delta bool, previous bool, version bool) int
	ensures
		(result == -2) == (delta && !previous)
		(result == -1) == (delta && previous && !version)
		(result == 0) == (!delta || (previous && version))
{
	if !delta { return 0 }
	if !previous { return -2 }
	if !version { return -1 }
	return 0
}

pub fn idb_copy(source bool, target bool, kind bool, key bool, history bool, fork bool) bool
	ensures
		result == (source && target && kind && key && history && fork)
		!source || !result || target
{
	return source && target && kind && key && history && fork
}

// Count complete actions per address before checking uniqueness. A create
// and a retirement in the same action have an empty lifetime.
pub fn idb_live_change(create bool, retire bool) int
	ensures
		result >= -1 && result <= 1
		(result == 1) == (create && !retire)
		(result == -1) == (!create && retire)
		(result == 0) == (create == retire)
{
	if create == retire { return 0 }
	if create { return 1 }
	return -1
}

pub fn idb_unique(live int) bool
	ensures
		result == (live == 0 || live == 1)
{
	return live >= 0 && live <= 1
}

pub fn idb_current_only(conversation bool, latest bool) bool
	ensures
		result == (!conversation || latest)
{
	return !conversation || latest
}

// 0 no deletion, 1 clear existing history before the replacement base,
// 2 clear all history at retirement. Historical records keep their tails.
pub fn idb_cleanup(current_only bool, base bool, retire bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (current_only && retire)
		(result == 1) == (current_only && !retire && base)
		(result == 0) == (!current_only || (!retire && !base))
{
	if !current_only { return 0 }
	if retire { return 2 }
	if base { return 1 }
	return 0
}

// A current-only address can be located in history. Its content cannot.
pub fn idb_read(current_only bool, current bool, alive bool) int
	ensures
		(result == -1) == (current_only && !current)
		(result == 0) == ((!current_only || current) && !alive)
		(result == 1) == ((!current_only || current) && alive)
{
	if current_only && !current { return -1 }
	if alive { return 1 }
	return 0
}

// Only a logical refusal before the first write of the failing batch
// permits earlier batches to commit. Every storage failure aborts them.
pub fn idb_refuse(validation bool, writing bool, storage_failure bool) bool
	ensures
		result == (validation && !writing && !storage_failure)
		!storage_failure || !result
{
	if writing || storage_failure { return false }
	return validation
}

pub fn idb_receipts(complete bool, aborted bool, accepted int, requested int) int
	ensures
		result >= 0
		(result > 0) == (complete && !aborted && accepted > 0 && accepted <= requested)
		result == 0 || result == accepted
		!aborted || result == 0
{
	if !complete || aborted || accepted < 1 || accepted > requested { return 0 }
	return accepted
}

// The exhausted sentinel is a valid persisted watermark, never a new ID.
pub fn idb_metadata(next_id i64, next_seq i64) bool
	ensures
		result == (next_id >= 2 && next_id <= 9007199254740992
			&& next_seq >= 1 && next_seq <= 9007199254740992)
{
	return next_id >= 2 && next_id <= 9007199254740992
		&& next_seq >= 1 && next_seq <= 9007199254740992
}

// Intersect all query filters even when an index can select only one.
pub fn idb_match(owner bool, kind bool, status bool, abort_requested bool, background bool) bool
	ensures
		result == (owner && kind && status && abort_requested && background)
{
	return owner && kind && status && abort_requested && background
}

// A session scan must stop at an invalid link, a cycle or the root.
// 0 means the root is reached, 1 follows a valid, unvisited parent.
pub fn idb_parent(parent bool, valid bool, seen bool) int
	ensures
		(result == 0) == !parent
		(result == 1) == (parent && valid && !seen)
		(result == -1) == (parent && (!valid || seen))
{
	if !parent { return 0 }
	if !valid || seen { return -1 }
	return 1
}

// A delta may only follow own fields. Veto reserved path segments,
// accidental array properties and out-of-bounds array accesses.
pub fn idb_path(reserved bool, array bool, index bool, within bool, present bool, insert bool) bool
	ensures
		result == (!reserved && (!array || (index && within)) && (present || insert))
		!reserved || !result
{
	if reserved || (array && (!index || !within)) { return false }
	return present || insert
}
