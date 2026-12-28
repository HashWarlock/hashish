module main

// SQLite-backed Durable Objects. The host supplies observations from
// workerd. Keep decisions here so both V and Wasm run the same gates.

// Only an omitted prefix selects the default tables. An explicit prefix
// must be a non-reserved ASCII SQLite identifier before any SQL is built.
pub fn cf_prefix(omitted bool, identifier bool, reserved bool) bool
	ensures
		result == (omitted || (identifier && !reserved))
		!result || omitted || !reserved
{
	if omitted { return true }
	return identifier && !reserved
}

// The host must compare the original BigInt to its i64 representation
// before passing it across the WebAssembly boundary, which wraps at 64 bits.
pub fn cf_bind_integer(fits_i64 bool, value i64) bool
	ensures
		result == (fits_i64 && value >= -9007199254740991 && value <= 9007199254740991)
		!result || fits_i64
{
	return fits_i64 && value >= -9007199254740991 && value <= 9007199254740991
}

pub fn cf_index_text(nul bool, well_formed bool) bool
	ensures
		result == (!nul && well_formed)
{
	return !nul && well_formed
}

// Uncontended synchronous Chord statements execute immediately. Hold the
// shared queue across every async operation, including read/modify/write.
pub fn cf_enqueue(pending bool, hold bool) bool
	ensures
		result == (pending || hold)
		!pending || result
{
	return pending || hold
}

pub fn cf_admit(closed bool, scoped bool, active bool) bool
	ensures
		result == (!closed && (!scoped || active))
		!closed || !result
		!scoped || active || !result
{
	if closed { return false }
	return !scoped || active
}

// Never interpret a missing version row of an existing database as new.
// -2 refuses damaged or future state, -1 is a fresh database. Pass only
// admitted versions to pi_schema_step for migration selection.
pub fn cf_version(exists bool, singleton bool, exact bool, version int) int
	ensures
		result >= -2 && result <= 3
		(result == -1) == !exists
		(result == -2) == (exists && (!singleton || !exact || version < 0 || version > 3))
		result < 0 || (exists && result == version)
{
	if !exists { return -1 }
	if !singleton || !exact || version < 0 || version > 3 { return -2 }
	return version
}

// Advance only after precisely one compare-and-set matched. Billing
// counters also include index writes and cannot establish this condition.
pub fn cf_advanced(from int, target int, matched_once bool) bool
	ensures
		result == (from >= 0 && from < 3 && target == from + 1 && matched_once)
		!result || target > from
{
	if from < 0 || from >= 3 { return false }
	return matched_once && target == from + 1
}

// A point or compound index lookup must bind every component. Only the
// final key (or created_at + id for an address) is a range.
pub fn cf_range_width(width int, lower int, upper int, address bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (width < 1 || width > 7 || lower != width || upper != width
			|| (address && width != 7))
		result != 2 || address
		result != 1 || !address
{
	if width < 1 || width > 7 || lower != width || upper != width { return 0 }
	if !address { return 1 }
	if width != 7 { return 0 }
	return 2
}
