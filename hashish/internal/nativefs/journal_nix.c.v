module nativefs

#include <sys/file.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>

fn C.flock(i32, i32) i32
fn C.renameat(i32, &char, i32, &char) i32
fn C.unlinkat(i32, &char, i32) i32
fn C.ftruncate(i32, u64) i32

// Pin the selected directory and original marker file. The directory lock
// owns the writer session. The separate marker lock covers one publication.
@[noinit]
pub struct Journal {
	parent i32
	dir    i32
	main   i32
	name   string
	writer bool
}

@[noinit]
pub struct JournalFile {
	fd i32
}

fn journal_regular(fd i32, private_file bool) bool {
	mut st := C.stat{}
	if C.fstat(fd, &st) != 0 || u32(st.st_mode) & u32(C.S_IFMT) != u32(C.S_IFREG)
		|| st.st_nlink != 1 || st.st_size < 0 {
		return false
	}
	return !private_file || (st.st_uid == u32(C.geteuid()) && u32(st.st_mode) & 0o077 == 0)
}

fn journal_same(dir i32, name string, fd i32) bool {
	mut path := C.stat{}
	mut actual := C.stat{}
	return C.fstatat(dir, &char(name.str), &path, C.AT_SYMLINK_NOFOLLOW) == 0
		&& C.fstat(fd, &actual) == 0 && path.st_dev == actual.st_dev && path.st_ino == actual.st_ino
}

pub fn open_journal(root string, name string, writer bool) !Journal {
	if !recovery_child(name) || root == '' || root.contains('\x00') { return error(journal_error) }
	flags := C.O_RDONLY | C.O_DIRECTORY | C.O_CLOEXEC | C.O_NOFOLLOW
	parent := C.open(&char(root.str), flags)
	if parent < 0 { return error(journal_error) }
	mut dir := i32(-1)
	mut main := i32(-1)
	mut ok := false
	defer {
		if !ok {
			if main >= 0 { C.close(main) }
			if dir >= 0 { C.close(dir) }
			C.close(parent)
		}
	}
	dir = C.openat(parent, &char(name.str), flags)
	if dir < 0 { return error(journal_error) }
	if writer {
		mut info := C.stat{}
		if C.fstat(dir, &info) != 0 || info.st_uid != u32(C.geteuid())
			|| u32(info.st_mode) & 0o077 != 0 || C.flock(dir, C.LOCK_EX | C.LOCK_NB) != 0 {
			return error(journal_error)
		}
	}
	main = C.openat(dir, c'main.jsonl', C.O_RDONLY | C.O_NONBLOCK | C.O_CLOEXEC | C.O_NOFOLLOW)
	if main < 0 || !journal_regular(main, writer) { return error(journal_error) }
	ok = true
	return Journal{parent, dir, main, name, writer}
}

pub fn (j Journal) current() bool {
	return journal_same(j.parent, j.name, j.dir) && journal_same(j.dir, 'main.jsonl', j.main)
		&& journal_regular(j.main, j.writer)
}

pub fn (j Journal) enter() bool {
	mode := if j.writer { C.LOCK_EX } else { C.LOCK_SH }
	return C.flock(j.main, mode | C.LOCK_NB) == 0
}

pub fn (j Journal) leave() {
	C.flock(j.main, C.LOCK_UN)
}

pub fn (j Journal) close() {
	C.close(j.main)
	C.close(j.dir)
	C.close(j.parent)
}

pub fn (j Journal) sync_dir() ! {
	if !j.writer || !sync_recovery(j.dir) { return error(journal_error) }
}

// expected == -1 creates a new name exclusively. Existing files must still
// have the exact length seen by the planner, including empty files.
pub fn (j Journal) open_output(name string, expected int) !JournalFile {
	if !j.writer || !recovery_child(name) || expected < -1 || !j.current() {
		return error(journal_error)
	}
	mut flags := C.O_WRONLY | C.O_APPEND | C.O_CLOEXEC | C.O_NOFOLLOW | C.O_NONBLOCK
	if expected == -1 { flags |= C.O_CREAT | C.O_EXCL }
	fd := C.openat(j.dir, &char(name.str), flags, 0o600)
	if fd < 0 { return error(journal_error) }
	mut info := C.stat{}
	if !journal_regular(fd, true) || C.fstat(fd, &info) != 0
		|| info.st_size != (if expected < 0 { 0 } else { expected })
		|| (name == 'main.jsonl' && !journal_same(j.dir, name, j.main)) {
		C.close(fd)
		return error(journal_error)
	}
	return JournalFile{fd}
}

pub fn (file JournalFile) append(data string) ! {
	mut offset := 0
	for offset < data.len {
		n := C.write(file.fd, unsafe { data.str + offset }, uint(data.len - offset))
		if n < 0 && C.errno == C.EINTR { continue }
		if n <= 0 { return error(journal_error) }
		offset += int(n)
	}
}

pub fn (file JournalFile) truncate(size int) ! {
	if size < 0 || C.ftruncate(file.fd, u64(size)) != 0 { return error(journal_error) }
}

pub fn (file JournalFile) sync() ! {
	if !sync_recovery(file.fd) || !journal_regular(file.fd, true) { return error(journal_error) }
}

pub fn (file JournalFile) close() ! {
	if C.close(file.fd) != 0 { return error(journal_error) }
}

pub fn (j Journal) discard(name string) ! {
	if !j.writer || !recovery_child(name) || name == 'main.jsonl' || !j.current()
		|| C.unlinkat(j.dir, &char(name.str), 0) != 0 {
		return error(journal_error)
	}
}

pub fn (j Journal) replace(name string) ! {
	temp := name + '.reclaim'
	if !j.writer || !recovery_child(name) || name == 'main.jsonl' || !j.current()
		|| C.renameat(j.dir, &char(temp.str), j.dir, &char(name.str)) != 0 {
		return error(journal_error)
	}
}
