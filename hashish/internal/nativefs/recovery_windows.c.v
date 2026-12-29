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

@[typedef]
struct C.SID_AND_ATTRIBUTES {
	Sid voidptr
}

@[typedef]
struct C.TOKEN_USER {
	User C.SID_AND_ATTRIBUTES
}

fn C.GetCurrentProcess() voidptr
fn C.OpenProcessToken(process voidptr, access u32, token &voidptr) bool
fn C.GetTokenInformation(token voidptr, kind int, info voidptr, size u32, required &u32) bool
fn C.ConvertSidToStringSidW(sid voidptr, text &&u16) bool
fn C.ConvertStringSecurityDescriptorToSecurityDescriptorW(text &u16, revision u32, descriptor &voidptr, length voidptr) bool
fn C.GetVolumeInformationByHandleW(handle voidptr, name voidptr, name_len u32, serial voidptr, max_len voidptr, flags voidptr, fs_name voidptr, fs_len u32) bool
fn C.CreateDirectoryW(path &u16, attributes voidptr) bool
fn C.FlushFileBuffers(handle voidptr) bool

// Native diagnostics contain only the operation and a numeric system error.
// The storage layer returns its generic refusal to the CLI.
fn publication_error(operation string, code u32) IError {
	return error_with_code('${recovery_failed} at ${operation} (Windows ${code})', int(code))
}

// The owner of a new object can be a group on elevated accounts. Resolve
// the actual token user and grant that SID directly, even for child files.
fn recovery_sid() !string {
	mut token := unsafe { nil }
	if !C.OpenProcessToken(C.GetCurrentProcess(), C.TOKEN_QUERY, &token) {
		return publication_error('OpenProcessToken', C.GetLastError())
	}
	defer { C.CloseHandle(token) }
	mut size := u32(0)
	C.GetTokenInformation(token, C.TokenUser, unsafe { nil }, 0, &size)
	if size < sizeof(C.TOKEN_USER) || size > 4096 {
		return publication_error('TokenUser size', C.GetLastError())
	}
	mut data := []u8{len: int(size)}
	if !C.GetTokenInformation(token, C.TokenUser, data.data, size, &size) {
		return publication_error('TokenUser', C.GetLastError())
	}
	user := unsafe { &C.TOKEN_USER(data.data) }
	mut text := &u16(unsafe { nil })
	if !C.ConvertSidToStringSidW(user.User.Sid, &text) {
		return publication_error('ConvertSidToStringSid', C.GetLastError())
	}
	defer { C.LocalFree(text) }
	return unsafe { string_from_wide(text) }
}

fn write_recovery_bytes(handle voidptr, data string) ! {
	mut offset := 0
	for offset < data.len {
		mut n := u32(0)
		if !C.WriteFile(handle, unsafe { data.str + offset }, u32(data.len - offset), voidptr(&n), unsafe { nil })
			|| n == 0 {
			return publication_error('WriteFile', C.GetLastError())
		}
		offset += int(n)
	}
	if !C.FlushFileBuffers(handle) {
		return publication_error('FlushFileBuffers', C.GetLastError())
	}
}

fn write_recovery_stage(path string, names []string, files map[string]string) ! {
	stage := local_handle(path, true) or {
		return publication_error('open staging directory', u32(err.code()))
	}
	defer { C.CloseHandle(stage) }
	for name in names {
		file := os.join_path(path, name).to_wide()
		handle := C.CreateFileW(file, C.GENERIC_WRITE, 0, unsafe { nil }, C.CREATE_NEW,
			C.FILE_FLAG_OPEN_REPARSE_POINT, unsafe { nil })
		code := C.GetLastError()
		unsafe { free(file) }
		if handle == voidptr(-1) { return publication_error('CreateFile', code) }
		write_recovery_bytes(handle, files[name]) or {
			C.CloseHandle(handle)
			return err
		}
		if C.CloseHandle(handle) == 0 { return publication_error('CloseHandle', C.GetLastError()) }
	}
}

fn publish_private_directory(root string, staging string, destination string, names []string, files map[string]string, guard ?fn () bool) ! {
	path := os.abs_path(root).replace('/', '\\')
	parent := publication_directory(path) or {
		return publication_error('open root', u32(err.code()))
	}
	defer { C.CloseHandle(parent) }
	mut flags := u32(0)
	if !C.GetVolumeInformationByHandleW(parent, 0, 0, 0, 0, &flags, 0, 0) {
		return publication_error('GetVolumeInformationByHandle', C.GetLastError())
	}
	if flags & u32(C.FILE_PERSISTENT_ACLS) == 0 {
		return error('Recovery requires persistent access control lists')
	}
	folder := os.join_path(path, staging)
	src := folder.to_wide()
	dst := os.join_path(path, destination).to_wide()
	defer {
		unsafe {
			free(src)
			free(dst)
		}
	}
	if C.GetFileAttributesW(src) != u32(C.INVALID_FILE_ATTRIBUTES)
		|| C.GetFileAttributesW(dst) != u32(C.INVALID_FILE_ATTRIBUTES) {
		return error(recovery_failed)
	}
	missing := C.GetLastError()
	if missing != C.ERROR_FILE_NOT_FOUND { return publication_error('GetFileAttributes', missing) }
	// Protected DACL set at creation. Files inherit only user and SYSTEM.
	sid := recovery_sid()!
	acl := ('O:' + sid + 'D:PAI(A;OICI;FA;;;' + sid + ')(A;OICI;FA;;;SY)').to_wide()
	defer { unsafe { free(acl) } }
	mut descriptor := unsafe { nil }
	if !C.ConvertStringSecurityDescriptorToSecurityDescriptorW(acl, C.SDDL_REVISION_1, &descriptor, 0) {
		return publication_error('ConvertStringSecurityDescriptor', C.GetLastError())
	}
	defer { C.LocalFree(descriptor) }
	mut security := C._SECURITY_ATTRIBUTES{}
	security.nLength = sizeof(C._SECURITY_ATTRIBUTES)
	security.lpSecurityDescriptor = descriptor
	if !C.CreateDirectoryW(src, &security) {
		code := C.GetLastError()
		if code == C.ERROR_ALREADY_EXISTS { return error(recovery_failed) }
		return publication_error('CreateDirectory', code)
	}
	// Release the stage's no-delete handle only after all writes. The root
	// remains pinned and MoveFileExW cannot replace a racing destination.
	write_recovery_stage(folder, names, files)!
	if check := guard {
		if !check() { return error(recovery_failed) }
	}
	if C.MoveFileExW(src, dst, C.MOVEFILE_WRITE_THROUGH) == 0 {
		return publication_error('MoveFileEx', C.GetLastError())
	}
}

fn move_directory_exclusive(root string, from string, to string) ! {
	path := os.abs_path(root).replace('/', '\\')
	parent := publication_directory(path)!
	defer { C.CloseHandle(parent) }
	src := os.join_path(path, from)
	dst := os.join_path(path, to)
	dir := publication_directory(src)!
	C.CloseHandle(dir)
	if C.MoveFileExW(src.to_wide(), dst.to_wide(), C.MOVEFILE_WRITE_THROUGH) == 0 {
		return error(recovery_failed)
	}
}
