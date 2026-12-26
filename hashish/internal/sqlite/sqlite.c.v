module sqlite

import hashish.internal.contracts

// Use SQLite's stable C ABI. The system library must include FTS5.
// Linux installations with only the versioned runtime library need GNU ld.
$if $pkgconfig('sqlite3') {
	#pkgconfig sqlite3
	// V needs an explicit link directive to emit the headerless C prototypes
	// when other modules use system headers. Keep pkg-config's search paths.
	#flag -lsqlite3
} $else $if linux {
	#flag -l:libsqlite3.so.0
} $else {
	#flag -lsqlite3
}

fn C.sqlite3_open_v2(&char, &voidptr, i32, &char) i32
fn C.sqlite3_close_v2(voidptr) i32
fn C.sqlite3_backup_init(voidptr, &char, voidptr, &char) voidptr
fn C.sqlite3_backup_step(voidptr, i32) i32
fn C.sqlite3_backup_finish(voidptr) i32
fn C.sqlite3_errmsg(voidptr) &char
fn C.sqlite3_exec(voidptr, &char, voidptr, voidptr, voidptr) i32
fn C.sqlite3_prepare_v2(voidptr, &char, i32, &voidptr, voidptr) i32
fn C.sqlite3_bind_text(voidptr, i32, &char, i32, voidptr) i32
fn C.sqlite3_step(voidptr) i32
fn C.sqlite3_reset(voidptr) i32
fn C.sqlite3_finalize(voidptr) i32
fn C.sqlite3_column_count(voidptr) i32
fn C.sqlite3_column_text(voidptr, i32) &u8
fn C.sqlite3_column_bytes(voidptr, i32) i32
fn C.sqlite3_bind_parameter_count(voidptr) i32
fn C.sqlite3_stmt_readonly(voidptr) i32
fn C.sqlite3_get_autocommit(voidptr) i32
fn C.sqlite3_changes(voidptr) i32
fn C.sqlite3_limit(voidptr, i32, i32) i32

pub struct Connection {
mut:
	handle voidptr
}

pub struct Statement {
	db     &Connection
	handle voidptr
}

pub fn open(path string, mode int) !&Connection {
	flags := contracts.sqlite_open_flags(mode, path.len, path.contains('\x00'))
	if flags == 0 {
		return error('Invalid SQLite path or access mode')
	}
	mut handle := unsafe { nil }
	code := C.sqlite3_open_v2(&char(path.str), &handle, flags, unsafe { nil })
	if isnil(handle) {
		return error('Unable to open SQLite database')
	}
	mut db := &Connection{ handle: handle }
	if code != 0 {
		err := db.failure()
		db.close()
		return err
	}
	return db
}

pub fn (mut db Connection) close() {
	if !isnil(db.handle) {
		C.sqlite3_close_v2(db.handle)
		db.handle = unsafe { nil }
	}
}

pub fn (snapshot &Connection) backup_from(file &Connection) ! {
	if isnil(snapshot.handle) || isnil(file.handle) {
		return error('Memory index is closed')
	}
	backup := C.sqlite3_backup_init(snapshot.handle, c'main', file.handle, c'main')
	if isnil(backup) {
		return snapshot.failure()
	}
	status := C.sqlite3_backup_step(backup, -1)
	finish := C.sqlite3_backup_finish(backup)
	if !contracts.sqlite_completed(status, finish) {
		return snapshot.failure()
	}
}

fn (db &Connection) failure() IError {
	return error('SQLite: ' + unsafe { cstring_to_vstring(C.sqlite3_errmsg(db.handle)) })
}

// Only constant schema and transaction statements use exec. All variable
// values go through prepared statements, including hashes and FTS queries.
pub fn (db &Connection) exec(statement string) ! {
	if isnil(db.handle) {
		return error('Memory index is closed')
	}
	if statement.contains('\x00') {
		return error('Invalid SQLite statement')
	}
	if C.sqlite3_exec(db.handle, &char(statement.str), 0, 0, 0) != 0 {
		return db.failure()
	}
}

pub fn (db &Connection) commit() ! {
	if isnil(db.handle) {
		return error('Memory index is closed')
	}
	active := C.sqlite3_get_autocommit(db.handle) == 0
	status := C.sqlite3_exec(db.handle, c'COMMIT', 0, 0, 0)
	if !contracts.sqlite_committed(active, status, C.sqlite3_get_autocommit(db.handle) != 0) {
		if status != 0 {
			return db.failure()
		}
		return error('SQLite transaction did not commit')
	}
}

pub fn (db &Connection) prepare(statement string) !Statement {
	if isnil(db.handle) {
		return error('Memory index is closed')
	}
	size := contracts.sqlite_bytes(statement.len)
	if size <= 0 || statement.contains('\x00') {
		return error('Invalid SQLite statement')
	}
	mut stmt := unsafe { nil }
	if C.sqlite3_prepare_v2(db.handle, &char(statement.str), size, &stmt, 0) != 0 {
		return db.failure()
	}
	if isnil(stmt) {
		return error('Empty SQLite statement')
	}
	return Statement{ db: db, handle: stmt }
}

fn (stmt Statement) bind(args []string, insert bool) ! {
	if isnil(stmt.db.handle) {
		return error('Memory index is closed')
	}
	if !contracts.sqlite_statement_ready(C.sqlite3_bind_parameter_count(stmt.handle), args.len,
		insert, C.sqlite3_stmt_readonly(stmt.handle) != 0, C.sqlite3_get_autocommit(stmt.db.handle) != 0) {
		return error('Invalid SQLite bindings, operation or transaction state')
	}
	// SQLITE_TRANSIENT makes SQLite copy each V string before returning.
	for i, value in args {
		size := contracts.sqlite_bytes(value.len)
		if size < 0 {
			return error('SQLite parameter too large')
		}
		if C.sqlite3_bind_text(stmt.handle, contracts.sqlite_parameter(i), &char(value.str), size, voidptr(-1)) != 0 {
			return stmt.db.failure()
		}
	}
}

// Enforce one changed row for inserts, upserts and metadata updates.
pub fn (stmt Statement) insert_one(args []string, missing string) ! {
	stmt.bind(args, true)!
	step := C.sqlite3_step(stmt.handle)
	reset := C.sqlite3_reset(stmt.handle)
	if !contracts.sqlite_inserted(step, reset, C.sqlite3_changes(stmt.db.handle),
		C.sqlite3_get_autocommit(stmt.db.handle) != 0) {
		if !contracts.sqlite_completed(step, reset) {
			return stmt.db.failure()
		}
		return error(missing)
	}
}

pub fn (stmt Statement) close() {
	C.sqlite3_finalize(stmt.handle)
}

// Keep the row-size limit on the selected connection. SQLITE_LIMIT_LENGTH
// is 0 in the stable SQLite ABI. SQLite may impose a stricter limit.
pub fn (db &Connection) limit_length(bytes int) ! {
	if isnil(db.handle) || bytes <= 0 { return error('Invalid SQLite limit') }
	C.sqlite3_limit(db.handle, 0, bytes)
	limit := C.sqlite3_limit(db.handle, 0, -1)
	if limit <= 0 || limit > bytes { return error('Cannot set SQLite limit') }
}

// A bound delete can affect zero or more rows. A statement error or
// unexpected end of the enclosing transaction must invalidate the batch.
pub fn (stmt Statement) delete_rows(args []string) ! {
	stmt.bind(args, true)!
	step := C.sqlite3_step(stmt.handle)
	reset := C.sqlite3_reset(stmt.handle)
	if !contracts.sqlite_completed(step, reset) || C.sqlite3_get_autocommit(stmt.db.handle) != 0 {
		return stmt.db.failure()
	}
}

pub fn (db &Connection) query(statement string, args []string) ![][]string {
	return db.query_limited(statement, args, max_int, max_i64)!
}

// Bound the result before allocating a new row or copying native text.
pub fn (db &Connection) query_limited(statement string, args []string, max_rows int, max_bytes i64) ![][]string {
	mut remaining := max_bytes
	stmt := db.prepare(statement)!
	defer { stmt.close() }
	stmt.bind(args, false)!
	count := C.sqlite3_column_count(stmt.handle)
	mut rows := [][]string{}
	for {
		read, complete := contracts.sqlite_query_step(C.sqlite3_step(stmt.handle))
		if complete {
			return rows
		}
		if !read {
			return db.failure()
		}
		if rows.len >= max_rows { return error('SQLite row limit exceeded') }
		mut row := []string{cap: count}
		for i in 0 .. count {
			text := C.sqlite3_column_text(stmt.handle, i)
			if isnil(text) {
				return error('Unexpected NULL in memory index')
			}
			size := C.sqlite3_column_bytes(stmt.handle, i)
			if size < 0 || size > remaining { return error('SQLite result limit exceeded') }
			remaining -= size
			// Column memory expires on the next step, even before finalize.
			row << unsafe { text.vstring_with_len(size).clone() }
		}
		rows << row
	}
	return rows
}
