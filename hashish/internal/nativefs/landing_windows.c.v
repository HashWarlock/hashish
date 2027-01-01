module nativefs

import os

// Rename and discard the open file by handle. This leaves no interval
// between closing the private stage and moving or deleting it by name.
// Resolve the entry point on TCC too, which lacks an import for it.
#define hashish_stage_info(api, file, kind, data, len) (((BOOL (WINAPI *)(HANDLE, int, LPVOID, DWORD))(api))((file), (kind), (data), (len)))

fn C.hashish_stage_info(api voidptr, file voidptr, kind int, data voidptr, length u32) i32
fn C.GetModuleHandleA(&char) voidptr
fn C.GetProcAddress(voidptr, &u8) voidptr

// FILE_RENAME_INFO has a DWORD union, a HANDLE, a byte count and a
// variable-length UTF-16 name. Use the host ABI for pointer alignment.
struct StageRename {
mut:
	replace u32
	parent  voidptr
	length  u32
	name    [32768]u16
}

fn (sink UploadSink) publish_local(api voidptr, root string, names []string, destination string,
	expected ?LocalIdentity, bytes i64) bool {
	handle := sink.file.handle
	mut data := [13]u32{}
	if !journal_regular(handle) || C.GetFileInformationByHandle(handle, voidptr(&data[0])) == 0
		|| i64((u64(data[8]) << 32) | data[9]) != bytes {
		return false
	}
	mut info := &StageRename{}
	wide := destination.replace('/', '\\').to_wide()
	defer { unsafe { free(wide) } }
	mut count := 0
	for count < info.name.len && unsafe { wide[count] } != 0 {
		info.name[count] = unsafe { wide[count] }
		count++
	}
	if count == 0 || count == info.name.len { return false }
	info.length = u32(count * 2)
	if before := expected {
		snap := prefix_under(root, names, 0) or { return false }
		if before != snap.file { return false }
		info.replace = 1
	}
	return C.hashish_stage_info(api, handle, 3, info, u32(sizeof(StageRename))) != 0
}

fn land_local(root string, names []string, stage string, expected ?LocalIdentity,
	produce fn (UploadSink) i64) !Landing {
	library := C.GetModuleHandleA(c'kernel32.dll')
	if library == 0 { return error(upload_failed) }
	api := C.GetProcAddress(library, c'SetFileInformationByHandle')
	if api == 0 { return error(upload_failed) }
	mut path := os.abs_path(root)
	mut folders := []voidptr{cap: names.len}
	defer {
		for h in folders { C.CloseHandle(h) }
	}
	folders << publication_directory(path)!
	for name in names[..names.len - 1] {
		path = os.join_path(path, name)
		folders << publication_directory(path)!
	}
	wide := os.join_path(path, stage).to_wide()
	defer { unsafe { free(wide) } }
	// DELETE access is required for FileRenameInfo and FileDispositionInfo.
	handle := C.CreateFileW(wide, u32(C.GENERIC_WRITE) | u32(C.FILE_READ_ATTRIBUTES) | u32(0x10000),
		0, unsafe { nil }, C.CREATE_NEW, C.FILE_FLAG_OPEN_REPARSE_POINT | C.FILE_FLAG_WRITE_THROUGH, unsafe { nil })
	if handle == voidptr(-1) { return error(upload_failed) }
	sink := UploadSink{JournalFile{handle}}
	bytes := produce(sink)
	moved := bytes >= 0 && sink.publish_local(api, root, names, os.join_path(path, names.last()), expected, bytes)
	discard := u8(1)
	finished := moved || C.hashish_stage_info(api, handle, 4, voidptr(&discard), 1) != 0
	return Landing{moved, C.CloseHandle(handle) != 0 && finished}
}
