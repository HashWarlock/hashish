module nativefs

import os

#flag windows -ladvapi32
#include <windows.h>
#include <sddl.h>

struct C._SECURITY_ATTRIBUTES {
mut:
	nLength              u32
	lpSecurityDescriptor voidptr
}

fn C.ConvertStringSecurityDescriptorToSecurityDescriptorW(text &u16, revision u32, descriptor &voidptr, length voidptr) bool
fn C.GetVolumeInformationByHandleW(handle voidptr, name voidptr, name_len u32, serial voidptr, max_len voidptr, flags voidptr, fs_name voidptr, fs_len u32) bool
fn C.CreateDirectoryW(path &u16, attributes voidptr) bool
fn C.FlushFileBuffers(handle voidptr) bool

fn write_recovery_bytes(handle voidptr, data string) bool {
	mut offset := 0
	for offset < data.len {
		mut n := u32(0)
		if !C.WriteFile(handle, unsafe { data.str + offset }, u32(data.len - offset), voidptr(&n), unsafe { nil })
			|| n == 0 {
			return false
		}
		offset += int(n)
	}
	return C.FlushFileBuffers(handle)
}

fn write_recovery_stage(path string, names []string, files map[string]string) ! {
	stage := local_handle(path, true) or { return error(recovery_failed) }
	defer { C.CloseHandle(stage) }
	for name in names {
		file := os.join_path(path, name).to_wide()
		handle := C.CreateFileW(file, C.GENERIC_WRITE, 0, unsafe { nil }, C.CREATE_NEW,
			C.FILE_FLAG_OPEN_REPARSE_POINT, unsafe { nil })
		unsafe { free(file) }
		if handle == voidptr(-1) { return error(recovery_failed) }
		ok := write_recovery_bytes(handle, files[name])
		if C.CloseHandle(handle) == 0 || !ok { return error(recovery_failed) }
	}
}

fn publish_private_directory(root string, staging string, destination string, names []string, files map[string]string) ! {
	path := os.abs_path(root).replace('/', '\\')
	parent := local_handle(path, true) or { return error(recovery_failed) }
	defer { C.CloseHandle(parent) }
	mut flags := u32(0)
	if !C.GetVolumeInformationByHandleW(parent, 0, 0, 0, 0, &flags, 0, 0)
		|| flags & u32(C.FILE_PERSISTENT_ACLS) == 0 {
		return error(recovery_failed)
	}
	folder := os.join_path(path, staging)
	src := folder.to_wide()
	dst := os.join_path(path, destination).to_wide()
	// Protected DACL inherited by files. Grant only the owner and SYSTEM.
	acl := 'D:P(A;OICI;FA;;;OW)(A;OICI;FA;;;SY)'.to_wide()
	defer {
		unsafe {
			free(acl)
			free(src)
			free(dst)
		}
	}
	if C.GetFileAttributesW(dst) != u32(C.INVALID_FILE_ATTRIBUTES) || C.GetLastError() != C.ERROR_FILE_NOT_FOUND {
		return error(recovery_failed)
	}
	mut descriptor := unsafe { nil }
	if !C.ConvertStringSecurityDescriptorToSecurityDescriptorW(acl, C.SDDL_REVISION_1, &descriptor, 0) {
		return error(recovery_failed)
	}
	defer { C.LocalFree(descriptor) }
	mut security := C._SECURITY_ATTRIBUTES{}
	security.nLength = sizeof(C._SECURITY_ATTRIBUTES)
	security.lpSecurityDescriptor = descriptor
	if !C.CreateDirectoryW(src, &security) { return error(recovery_failed) }
	// Release the stage's no-delete handle only after all writes. The root
	// remains pinned and MoveFileExW cannot replace a racing destination.
	write_recovery_stage(folder, names, files)!
	if C.MoveFileExW(src, dst, C.MOVEFILE_WRITE_THROUGH) == 0 { return error(recovery_failed) }
}
