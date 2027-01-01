module nativefs

import os

fn C.GetFileInformationByHandle(handle voidptr, information voidptr) i32
fn C.GetFileType(handle voidptr) u32

// Keep each checked handle open without delete or write sharing through
// the read. OPEN_REPARSE_POINT inspects the component itself. Directory
// handles require BACKUP_SEMANTICS even for ordinary user-mode access.
fn local_handle(path string, directory bool) !voidptr {
	return checked_handle(path, directory, u32(C.FILE_SHARE_READ))
}

// Directory renames can reopen the destination parent with add-subdirectory
// access. Share writes for publication only. Never share delete access.
fn publication_directory(path string) !voidptr {
	return checked_handle(path, true, u32(C.FILE_SHARE_READ) | u32(C.FILE_SHARE_WRITE))
}

fn checked_handle(path string, directory bool, sharing u32) !voidptr {
	wide := path.replace('/', '\\').to_wide()
	defer {
		unsafe { free(wide) }
	}
	flags := u32(C.FILE_FLAG_OPEN_REPARSE_POINT) | u32(C.FILE_FLAG_BACKUP_SEMANTICS)
	access := if directory {
		u32(C.FILE_LIST_DIRECTORY) | u32(C.FILE_READ_ATTRIBUTES)
	} else {
		u32(C.GENERIC_READ)
	}
	handle := C.CreateFileW(wide, access, sharing, unsafe { nil },
		u32(C.OPEN_EXISTING), flags, unsafe { nil })
	if handle == voidptr(-1) {
		return error_with_code('Cannot open local file', int(C.GetLastError()))
	}
	// BY_HANDLE_FILE_INFORMATION has 13 DWORDs. Word 0 holds attributes
	// and word 10 the link count, following the two size words.
	mut info := [13]u32{}
	if C.GetFileType(handle) != u32(C.FILE_TYPE_DISK)
		|| C.GetFileInformationByHandle(handle, voidptr(&info[0])) == 0
		|| info[0] & u32(C.FILE_ATTRIBUTE_REPARSE_POINT) != 0
		|| (info[0] & u32(C.FILE_ATTRIBUTE_DIRECTORY) != 0) != directory
		|| (!directory && info[10] != 1) {
		C.CloseHandle(handle)
		return error('Expected a regular local path')
	}
	return handle
}

// Win32 takes LARGE_INTEGER by value, even on 64-bit targets. Use the
// SDK typedef so the generated call passes the union and preserves both words.
@[typedef]
struct C.LARGE_INTEGER {
mut:
	QuadPart i64
}

fn C.SetFilePointerEx(handle voidptr, distance C.LARGE_INTEGER, position &C.LARGE_INTEGER, method u32) i32

fn seek_local(handle voidptr, offset i64) ! {
	distance := C.LARGE_INTEGER{QuadPart: offset}
	mut position := C.LARGE_INTEGER{}
	if C.SetFilePointerEx(handle, distance, &position, C.FILE_BEGIN) == 0
		|| position.QuadPart != offset {
		return error('Cannot seek local file')
	}
}

fn local_read(root string, parts []string, maximum int, exact bool, expected ?LocalIdentity, offset i64) !LocalSnapshot {
	mut path := os.abs_path(root)
	mut handles := []voidptr{cap: parts.len + 1}
	defer {
		for handle in handles { C.CloseHandle(handle) }
	}
	handles << local_handle(path, true)!
	for i, part in parts {
		path = os.join_path(path, part)
		handles << local_handle(path, i + 1 < parts.len)!
	}
	mut data := [13]u32{}
	if C.GetFileInformationByHandle(handles.last(), voidptr(&data[0])) == 0 {
		return error('Cannot inspect local file')
	}
	// Volume serial, 64-bit file index and 64-bit length, in DWORDs.
	id := LocalIdentity{
		device: data[7]
		inode:  (u64(data[11]) << 32) | data[12]
		size:   i64((u64(data[8]) << 32) | data[9])
	}
	if !exact {
		id.check_window(expected, offset, maximum)!
		if offset > 0 {
			seek_local(handles.last(), offset)!
		}
	}
	capacity := if exact { id.checked_size(maximum, expected)! } else if id.size > 0 && id.size < maximum { int(id.size) } else { maximum }
	mut bytes := []u8{len: capacity}
	mut total := 0
	for total < capacity {
		mut got := u32(0)
		if !C.ReadFile(handles.last(), bytes[total..].data, u32(capacity - total), voidptr(&got), unsafe { nil }) {
			return error('Cannot read local file')
		}
		if got == 0 { break }
		total += int(got)
	}
	if exact && total != capacity { return error('Local file changed while reading') }
	bytes.trim(total)
	// Last write time in 100 ns intervals since 1601, as two DWORDs.
	ticks := (u64(data[6]) << 32) | data[5]
	ms := i64(ticks / 10000) - 11644473600000
	return LocalSnapshot{ file: id, data: bytes, mtime_ms: ms }
}
