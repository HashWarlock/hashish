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

// Hold each checked directory without write/delete sharing through the
// enumeration. read_under separately verifies the link count on the file.
pub fn regular_sizes_under(root string, parts []string, include fn (string) bool, limit int) !map[string]u64 {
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
	mut sizes := map[string]u64{}
	for {
		name := unsafe { string_from_wide(&data.cFileName[0]) }
		if name !in ['.', '..'] && include(name) {
			if sizes.len >= limit || name in sizes { return error('Invalid local file set') }
			if data.dwFileAttributes & u32(C.FILE_ATTRIBUTE_REPARSE_POINT | C.FILE_ATTRIBUTE_DIRECTORY | C.FILE_ATTRIBUTE_DEVICE) != 0 {
				return error('Expected a regular local file')
			}
			sizes[name] = (u64(data.nFileSizeHigh) << 32) | u64(data.nFileSizeLow)
		}
		if C.FindNextFileW(listing, voidptr(&data)) == 0 {
			if C.GetLastError() != C.ERROR_NO_MORE_FILES {
				return error('Cannot list local directory')
			}
			break
		}
	}
	return sizes
}
