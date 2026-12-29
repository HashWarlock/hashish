module nativefs

#include <stdio.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

$if linux {
	#include <sys/syscall.h>
	#include <linux/fs.h>
}

fn C.mkdirat(parent i32, path &char, mode u32) i32
fn C.fsync(fd i32) i32
fn C.renameatx_np(old_parent i32, old_name &char, new_parent i32, new_name &char, flags u32) i32

fn sync_recovery(fd i32) bool {
	for C.fsync(fd) != 0 {
		if C.errno != C.EINTR { return false }
	}
	return true
}

fn write_recovery_bytes(fd i32, data string) bool {
	mut offset := 0
	for offset < data.len {
		n := C.write(fd, unsafe { data.str + offset }, uint(data.len - offset))
		if n < 0 && C.errno == C.EINTR { continue }
		if n <= 0 { return false }
		offset += int(n)
	}
	mut info := C.stat{}
	return sync_recovery(fd) && C.fstat(fd, &info) == 0 && info.st_nlink == 1
		&& info.st_size == data.len && u32(info.st_mode) & 0o777 == 0o600
}

fn write_recovery_files(stage i32, names []string, files map[string]string) ! {
	for name in names {
		fd := C.openat(stage, &char(name.str), C.O_WRONLY | C.O_CREAT | C.O_EXCL | C.O_CLOEXEC | C.O_NOFOLLOW, 0o600)
		if fd < 0 { return error(recovery_failed) }
		ok := write_recovery_bytes(fd, files[name])
		if C.close(fd) != 0 || !ok { return error(recovery_failed) }
	}
	if !sync_recovery(stage) { return error(recovery_failed) }
}

// A destination check before staging saves work. Only an exclusive rename
// protects against another publisher creating even an empty directory later.
fn rename_recovery(parent i32, staging string, destination string) bool {
	$if linux {
		return unsafe { C.syscall(C.SYS_renameat2, parent, staging.str, parent, destination.str, C.RENAME_NOREPLACE) == 0 }
	} $else $if macos {
		return C.renameatx_np(parent, &char(staging.str), parent, &char(destination.str), C.RENAME_EXCL) == 0
	} $else {
		return false
	}
}

fn publish_private_directory(root string, staging string, destination string, names []string, files map[string]string, guard ?fn () bool) ! {
	flags := C.O_DIRECTORY | C.O_RDONLY | C.O_CLOEXEC | C.O_NOFOLLOW
	parent := C.open(&char(root.str), flags)
	if parent < 0 { return error(recovery_failed) }
	defer { C.close(parent) }
	mut entry := C.stat{}
	if C.fstatat(parent, &char(destination.str), &entry, C.AT_SYMLINK_NOFOLLOW) == 0
		|| C.errno != C.ENOENT || C.mkdirat(parent, &char(staging.str), 0o700) != 0 {
		return error(recovery_failed)
	}
	// Never recursively remove a failed stage by name. It could have been
	// moved or replaced. All file creation is relative to the pinned handle.
	stage := C.openat(parent, &char(staging.str), flags)
	if stage < 0 { return error(recovery_failed) }
	defer { C.close(stage) }
	mut info := C.stat{}
	if C.fstat(stage, &info) != 0 || info.st_uid != u32(C.geteuid()) || u32(info.st_mode) & 0o777 != 0o700 {
		return error(recovery_failed)
	}
	write_recovery_files(stage, names, files)!
	if check := guard {
		if !check() { return error(recovery_failed) }
	}
	if C.fstatat(parent, &char(staging.str), &entry, C.AT_SYMLINK_NOFOLLOW) != 0
		|| info.st_dev != entry.st_dev || info.st_ino != entry.st_ino
		|| !rename_recovery(parent, staging, destination) {
		return error(recovery_failed)
	}
	if !sync_recovery(parent) { return error('Published directory sync failed') }
}

fn move_directory_exclusive(root string, from string, to string) ! {
	parent := C.open(&char(root.str), C.O_DIRECTORY | C.O_RDONLY | C.O_CLOEXEC | C.O_NOFOLLOW)
	if parent < 0 { return error(recovery_failed) }
	defer { C.close(parent) }
	mut entry := C.stat{}
	if C.fstatat(parent, &char(from.str), &entry, C.AT_SYMLINK_NOFOLLOW) != 0
		|| u32(entry.st_mode) & u32(C.S_IFMT) != u32(C.S_IFDIR)
		|| !rename_recovery(parent, from, to) || !sync_recovery(parent) {
		return error(recovery_failed)
	}
}
