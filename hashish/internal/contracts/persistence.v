module contracts

// Accept read-only, read/write existing and read/write with creation.
// SQLite treats an empty name as a temporary file and a NUL ends the native path early.
// A zero result denies the open before calling SQLite.
pub fn sqlite_open_flags(mode int, path_bytes int, has_nul bool) i32
	ensures
		result == 0 || result == 1 || result == 2 || result == 6
		(result == 1) == (mode == 1 && path_bytes > 0 && !has_nul)
		(result == 2) == (mode == 2 && path_bytes > 0 && !has_nul)
		(result == 6) == (mode == 6 && path_bytes > 0 && !has_nul)
{
	if path_bytes <= 0 || has_nul {
		return 0
	}
	if mode == 1 || mode == 2 || mode == 6 {
		return i32(mode)
	}
	return 0
}

// SQLite uses a signed 32-bit byte count. A negative count would silently
// switch to NUL termination. Reject it before prepare or bind.
pub fn sqlite_bytes(size int) i32
	ensures
		(result == -1) == (size < 0 || size > 2147483647)
		result == -1 || (result >= 0 && result == size)
{
	if size < 0 || size > 2147483647 {
		return -1
	}
	return i32(size)
}

// Reset keeps the old bindings. Require a full rebind every time, and
// never start a write outside an explicit transaction.
pub fn sqlite_statement_ready(parameters i32, supplied int, insert bool, readonly bool, autocommit bool) bool
	ensures
		result == (parameters >= 0 && parameters == supplied && insert != readonly
			&& (!insert || !autocommit))
		!result || supplied <= 2147483647
{
	if parameters < 0 || parameters != supplied {
		return false
	}
	if insert {
		return !readonly && !autocommit
	}
	return readonly
}

// The statement gate bounds the number of arguments. SQLite indices start
// at one, so the final legal zero-based position is INT32_MAX - 1.
pub fn sqlite_parameter(position int) i32
	requires
		0 <= position && position < 2147483647
	ensures
		result >= 1 && result <= 2147483647
		result == position + 1
{
	return i32(position + 1)
}

// Only SQLITE_ROW permits a column read. Only SQLITE_DONE publishes rows.
pub fn sqlite_query_step(code i32) (read bool, complete bool)
	ensures
		read == (code == 100)
		complete == (code == 101)
		!read || !complete
{
	return code == 100, code == 101
}

// Both backup_step/backup_finish and step/reset must report completion.
pub fn sqlite_completed(step i32, cleanup i32) bool
	ensures
		result == (step == 101 && cleanup == 0)
{
	return step == 101 && cleanup == 0
}

// An ignored INSERT may report DONE without modifying a row. Each prepared
// write must change exactly one row and leave the transaction open.
pub fn sqlite_inserted(step i32, reset i32, changes i32, autocommit bool) bool
	ensures
		result == (step == 101 && reset == 0 && changes == 1 && !autocommit)
{
	return sqlite_completed(step, reset) && changes == 1 && !autocommit
}

// A receipt may only follow a successful COMMIT that actually ended the
// explicit transaction. Some errors automatically roll back a transaction.
pub fn sqlite_committed(active bool, status i32, autocommit bool) bool
	ensures
		result == (active && status == 0 && autocommit)
{
	return active && status == 0 && autocommit
}
