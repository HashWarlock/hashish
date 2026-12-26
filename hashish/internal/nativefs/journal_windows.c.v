module nativefs

import os

#include <windows.h>

fn C.LockFile(voidptr, u32, u32, u32, u32) bool
fn C.UnlockFile(voidptr, u32, u32, u32, u32) bool
fn C.SetFilePointer(voidptr, i32, voidptr, u32) u32
fn C.SetEndOfFile(voidptr) bool
fn C.DeleteFileW(&u16) bool

// Two distinct one-byte locks beyond the 16 MiB file limit. Closing the
// main handle also releases both locks on process termination.
const journal_writer_offset = u32(0x40000000)
const journal_view_offset = u32(0x40000001)

@[noinit]
pub struct Journal {
	parent voidptr
	dir    voidptr
	main   voidptr
	path   string
	writer bool
}

@[noinit]
pub struct JournalFile {
	handle voidptr
}

pub fn open_journal(root string, name string, writer bool) !Journal {
	if !recovery_child(name) || root == '' || root.contains('\x00') { return error(journal_error) }
	base := os.abs_path(root)
	path := os.join_path(base, name)
	parent := publication_directory(base)!
	dir := publication_directory(path) or {
		C.CloseHandle(parent)
		return error(journal_error)
	}
	main := checked_handle(os.join_path(path, 'main.jsonl'), false, u32(C.FILE_SHARE_READ) |
		u32(C.FILE_SHARE_WRITE)) or {
		C.CloseHandle(dir)
		C.CloseHandle(parent)
		return error(journal_error)
	}
	j := Journal{parent, dir, main, path, writer}
	if writer && !C.LockFile(main, journal_writer_offset, 0, 1, 0) {
		j.close()
		return error(journal_error)
	}
	return j
}

fn journal_regular(handle voidptr) bool {
	mut info := [13]u32{}
	return C.GetFileType(handle) == u32(C.FILE_TYPE_DISK)
		&& C.GetFileInformationByHandle(handle, voidptr(&info[0])) != 0
		&& info[0] & u32(C.FILE_ATTRIBUTE_DIRECTORY | C.FILE_ATTRIBUTE_REPARSE_POINT) == 0
		&& info[10] == 1
}

pub fn (j Journal) current() bool {
	// No handle in the pinned path shares delete access.
	return journal_regular(j.main)
}

pub fn (j Journal) enter() bool {
	return C.LockFile(j.main, journal_view_offset, 0, 1, 0)
}

pub fn (j Journal) leave() {
	C.UnlockFile(j.main, journal_view_offset, 0, 1, 0)
}

pub fn (j Journal) close() {
	C.CloseHandle(j.main)
	C.CloseHandle(j.dir)
	C.CloseHandle(j.parent)
}

// Win32 has no supported unprivileged directory fsync. New files use
// write-through, file flushes and write-through replacement below.
pub fn (j Journal) sync_dir() ! {
	if !j.writer || !j.current() { return error(journal_error) }
}

pub fn (j Journal) open_output(name string, expected int) !JournalFile {
	if !j.writer || !recovery_child(name) || expected < -1 || !j.current() {
		return error(journal_error)
	}
	path := os.join_path(j.path, name).to_wide()
	defer { unsafe { free(path) } }
	mode := if expected < 0 { C.CREATE_NEW } else { C.OPEN_EXISTING }
	handle := C.CreateFileW(path, C.GENERIC_WRITE, C.FILE_SHARE_READ, unsafe { nil }, mode,
		C.FILE_FLAG_OPEN_REPARSE_POINT | C.FILE_FLAG_WRITE_THROUGH, unsafe { nil })
	if handle == voidptr(-1) { return error(journal_error) }
	mut info := [13]u32{}
	size := if expected < 0 { u32(0) } else { u32(expected) }
	if !journal_regular(handle) || C.GetFileInformationByHandle(handle, voidptr(&info[0])) == 0
		|| info[8] != 0 || info[9] != size || C.SetFilePointer(handle, 0, 0, C.FILE_END) != size {
		C.CloseHandle(handle)
		return error(journal_error)
	}
	return JournalFile{handle}
}

pub fn (file JournalFile) append(data string) ! {
	mut offset := 0
	for offset < data.len {
		mut n := u32(0)
		if !C.WriteFile(file.handle, unsafe { data.str + offset }, u32(data.len - offset), voidptr(&n), unsafe { nil })
			|| n == 0 {
			return error(journal_error)
		}
		offset += int(n)
	}
}

pub fn (file JournalFile) truncate(size int) ! {
	if size < 0 || C.SetFilePointer(file.handle, size, 0, C.FILE_BEGIN) != u32(size)
		|| !C.SetEndOfFile(file.handle) {
		return error(journal_error)
	}
}

pub fn (file JournalFile) sync() ! {
	if !C.FlushFileBuffers(file.handle) || !journal_regular(file.handle) {
		return error(journal_error)
	}
}

pub fn (file JournalFile) close() ! {
	if C.CloseHandle(file.handle) == 0 { return error(journal_error) }
}

pub fn (j Journal) discard(name string) ! {
	if !j.writer || !recovery_child(name) || name == 'main.jsonl' || !j.current() {
		return error(journal_error)
	}
	path := os.join_path(j.path, name).to_wide()
	defer { unsafe { free(path) } }
	if !C.DeleteFileW(path) { return error(journal_error) }
}

pub fn (j Journal) replace(name string) ! {
	if !j.writer || !recovery_child(name) || name == 'main.jsonl' || !j.current() {
		return error(journal_error)
	}
	src := os.join_path(j.path, name + '.reclaim').to_wide()
	dst := os.join_path(j.path, name).to_wide()
	defer {
		unsafe {
			free(src)
			free(dst)
		}
	}
	if C.MoveFileExW(src, dst, C.MOVEFILE_REPLACE_EXISTING | C.MOVEFILE_WRITE_THROUGH) == 0 {
		return error(journal_error)
	}
}
