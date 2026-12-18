module hashish

// Use SQLite's stable C ABI. The system library must include FTS5.
// Linux installations with only the versioned runtime library need GNU ld.
$if $pkgconfig('sqlite3') {
	#pkgconfig sqlite3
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

const sqlite_read_only = 1
const sqlite_read_write_create = 2 | 4
const sqlite_row = 100
const sqlite_done = 101

struct SqlConnection {
mut:
	handle voidptr
}

struct SqlStatement {
	db     &SqlConnection
	handle voidptr
}

fn connect_sqlite(path string, flags int) !&SqlConnection {
	if path.contains('\x00') {
		return error('Invalid SQLite path')
	}
	mut handle := unsafe { nil }
	code := C.sqlite3_open_v2(&char(path.str), &handle, flags, unsafe { nil })
	if isnil(handle) {
		return error('Unable to open SQLite database')
	}
	mut db := &SqlConnection{ handle: handle }
	if code != 0 {
		err := db.failure()
		db.close()
		return err
	}
	return db
}

fn (mut db SqlConnection) close() {
	if !isnil(db.handle) {
		C.sqlite3_close_v2(db.handle)
		db.handle = unsafe { nil }
	}
}

// Windows SQLite handles prevent replacing an open index. Release the file
// after copying its committed pages, preserving the reader's old snapshot
// across sync. Never use this for writable state.
fn detached_snapshot(path string) !&SqlConnection {
	mut file := connect_sqlite(path, sqlite_read_only)!
	defer { file.close() }
	mut snapshot := connect_sqlite(':memory:', sqlite_read_write_create)!
	mut opened := false
	defer {
		if !opened { snapshot.close() }
	}
	backup := C.sqlite3_backup_init(snapshot.handle, c'main', file.handle, c'main')
	if isnil(backup) {
		return snapshot.failure()
	}
	status := C.sqlite3_backup_step(backup, -1)
	if C.sqlite3_backup_finish(backup) != 0 || status != sqlite_done {
		return snapshot.failure()
	}
	snapshot.exec('PRAGMA query_only = ON')!
	opened = true
	return snapshot
}

fn (db &SqlConnection) failure() IError {
	return error('SQLite: ' + unsafe { cstring_to_vstring(C.sqlite3_errmsg(db.handle)) })
}

// Only constant schema and transaction statements use exec. All variable
// values go through prepared statements, including hashes and FTS queries.
fn (db &SqlConnection) exec(statement string) ! {
	if C.sqlite3_exec(db.handle, &char(statement.str), 0, 0, 0) != 0 {
		return db.failure()
	}
}

fn (db &SqlConnection) prepare(statement string) !SqlStatement {
	if isnil(db.handle) {
		return error('Memory index is closed')
	}
	mut stmt := unsafe { nil }
	if C.sqlite3_prepare_v2(db.handle, &char(statement.str), statement.len, &stmt, 0) != 0 {
		return db.failure()
	}
	return SqlStatement{ db: db, handle: stmt }
}

fn (stmt SqlStatement) bind(args []string) ! {
	// SQLITE_TRANSIENT makes SQLite copy each V string before returning.
	for i, value in args {
		if C.sqlite3_bind_text(stmt.handle, i + 1, &char(value.str), value.len, voidptr(-1)) != 0 {
			return stmt.db.failure()
		}
	}
}

fn (stmt SqlStatement) run(args []string) ! {
	stmt.bind(args)!
	if C.sqlite3_step(stmt.handle) != sqlite_done || C.sqlite3_reset(stmt.handle) != 0 {
		return stmt.db.failure()
	}
}

fn (stmt SqlStatement) close() {
	C.sqlite3_finalize(stmt.handle)
}

fn (db &SqlConnection) query(statement string, args []string) ![][]string {
	stmt := db.prepare(statement)!
	defer { stmt.close() }
	stmt.bind(args)!
	count := C.sqlite3_column_count(stmt.handle)
	mut rows := [][]string{}
	for {
		code := C.sqlite3_step(stmt.handle)
		if code == sqlite_done {
			return rows
		}
		if code != sqlite_row {
			return db.failure()
		}
		mut row := []string{cap: count}
		for i in 0 .. count {
			text := C.sqlite3_column_text(stmt.handle, i)
			if isnil(text) {
				return error('Unexpected NULL in memory index')
			}
			size := C.sqlite3_column_bytes(stmt.handle, i)
			// Column memory expires on the next step, even before finalize.
			row << unsafe { text.vstring_with_len(size).clone() }
		}
		rows << row
	}
	return rows
}
