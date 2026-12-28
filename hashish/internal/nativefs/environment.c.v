module nativefs

import os

// A fresh device/inode pair detects a replaced working directory. Windows
// CRT stat returns zero for the file index, so read it from the handle.
pub fn environment_directory(path string) !LocalIdentity {
	$if windows {
		handle := publication_directory(path)!
		defer { C.CloseHandle(handle) }
		mut info := [13]u32{}
		if C.GetFileInformationByHandle(handle, voidptr(&info[0])) == 0 {
			return error('invalid')
		}
		return LocalIdentity{ device: info[7], inode: (u64(info[11]) << 32) | info[12] }
	} $else {
		stat := os.lstat(path)!
		if stat.get_filetype() != .directory { return error('not_directory') }
		return LocalIdentity{ device: stat.dev, inode: stat.inode }
	}
}

pub fn flush_environment(path string, directory bool) ! {
	$if windows {
		wide := path.to_wide()
		defer { unsafe { free(wide) } }
		flags := u32(C.FILE_FLAG_OPEN_REPARSE_POINT) | u32(C.FILE_FLAG_BACKUP_SEMANTICS)
		handle := C.CreateFileW(wide, u32(C.GENERIC_WRITE), u32(C.FILE_SHARE_READ) | u32(C.FILE_SHARE_WRITE),
			unsafe { nil }, u32(C.OPEN_EXISTING), flags, unsafe { nil })
		if handle == voidptr(-1) { return error('unknown') }
		defer { C.CloseHandle(handle) }
		mut info := [13]u32{}
		if C.GetFileInformationByHandle(handle, voidptr(&info[0])) == 0
			|| info[0] & u32(C.FILE_ATTRIBUTE_REPARSE_POINT) != 0
			|| (info[0] & u32(C.FILE_ATTRIBUTE_DIRECTORY) != 0) != directory
			|| !C.FlushFileBuffers(handle) {
			return error('unknown')
		}
	} $else {
		flags := C.O_RDONLY | C.O_NOFOLLOW | C.O_NONBLOCK | C.O_CLOEXEC
		fd := C.open(&char(path.str), if directory { flags | C.O_DIRECTORY } else { flags })
		if fd < 0 { return error('unknown') }
		defer { C.close(fd) }
		mut stat := C.stat{}
		mask := if directory { u32(C.S_IFDIR) } else { u32(C.S_IFREG) }
		if C.fstat(fd, &stat) != 0 || (u32(stat.st_mode) & u32(C.S_IFMT)) != mask
			|| !sync_recovery(fd) {
			return error('unknown')
		}
	}
}
