module nativefs

#include <windows.h>

@[noinit]
pub struct ServiceLock {
	handle voidptr
pub:
	held bool
}

// Under the current user's protected profile. Deny reparse points.
pub fn check_service_dir(path string) ! {
	handle := publication_directory(path)!
	C.CloseHandle(handle)
}

pub fn try_service_lock(path string) !ServiceLock {
	wide := path.replace('/', '\\').to_wide()
	defer { unsafe { free(wide) } }
	handle := C.CreateFileW(wide, u32(C.GENERIC_READ), u32(C.FILE_SHARE_READ) | u32(C.FILE_SHARE_WRITE),
		unsafe { nil }, u32(C.OPEN_ALWAYS), u32(C.FILE_FLAG_OPEN_REPARSE_POINT), unsafe { nil })
	if handle == voidptr(-1) { return error('Cannot open service lock') }
	if journal_regular(handle) {
		if C.LockFile(handle, 0, 0, 1, 0) { return ServiceLock{handle, true} }
		if C.GetLastError() == C.ERROR_LOCK_VIOLATION {
			C.CloseHandle(handle)
			return ServiceLock{voidptr(0), false}
		}
	}
	C.CloseHandle(handle)
	return error('Cannot lock service state')
}

pub fn (guard ServiceLock) release() {
	if guard.held { C.CloseHandle(guard.handle) }
}
