module nativefs

import os

@[typedef]
struct C.WIN32_FIND_DATAW {
	dwFileAttributes u32
	nFileSizeHigh    u32
	nFileSizeLow     u32
	cFileName        [260]u16
}

fn C.FindNextFileW(handle voidptr, data voidptr) i32

// A find record has no link count. Reopen the file without following
// reparse points before releasing metadata from a workspace listing.
fn single_file(path string, name string) bool {
	handle := local_handle(os.join_path(path, name), false) or { return false }
	C.CloseHandle(handle)
	return true
}

// Hold each checked directory without write/delete sharing through the
// enumeration. read_under separately verifies the link count on the file.
fn list_under(root string, parts []string, include fn (string) bool, limit int, browse bool, _ bool,
	more fn () bool, record ?fn (string, bool)) !map[string]LocalEntry {
	mut path := os.abs_path(root)
	mut handles := []voidptr{cap: parts.len + 1}
	defer {
		for handle in handles { C.CloseHandle(handle) }
	}
	handles << local_handle(path, true)!
	for part in parts {
		path = os.join_path(path, part)
		handles << local_handle(path, true)!
	}
	pattern := os.join_path(path, '*').replace('/', '\\').to_wide()
	defer { unsafe { free(pattern) } }
	mut data := C.WIN32_FIND_DATAW{}
	listing := C.FindFirstFileW(pattern, voidptr(&data))
	if listing == voidptr(-1) { return error('Cannot list local directory') }
	defer { C.FindClose(listing) }
	mut sizes := map[string]LocalEntry{}
	for {
		name := unsafe { string_from_wide(&data.cFileName[0]) }
		if name !in ['.', '..'] && !more() { break }
		if name !in ['.', '..'] && include(name) {
			if sizes.len >= limit || name in sizes { return error('Invalid local file set') }
			special := data.dwFileAttributes & u32(C.FILE_ATTRIBUTE_REPARSE_POINT | C.FILE_ATTRIBUTE_DEVICE) != 0
			folder := data.dwFileAttributes & u32(C.FILE_ATTRIBUTE_DIRECTORY) != 0
			if !browse && (special || folder) { return error('Expected a regular local file') }
			if !special && (!browse || folder || single_file(path, name)) {
				size := (u64(data.nFileSizeHigh) << 32) | u64(data.nFileSizeLow)
				sizes[name] = LocalEntry{ folder: folder, size: size }
			}
		}
		if record != none && name !in ['.', '..'] { scanned(name, sizes, record) }
		if C.FindNextFileW(listing, voidptr(&data)) == 0 {
			if C.GetLastError() != C.ERROR_NO_MORE_FILES {
				return error('Cannot list local directory')
			}
			break
		}
	}
	return sizes
}
