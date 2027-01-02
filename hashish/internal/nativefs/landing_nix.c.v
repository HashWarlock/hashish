module nativefs

#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

fn landing_parent(root string, names []string) !i32 {
	flags := C.O_RDONLY | C.O_DIRECTORY | C.O_CLOEXEC | C.O_NOFOLLOW | C.O_NONBLOCK
	mut parent := C.open(&char(root.str), flags)
	if parent < 0 { return error(upload_failed) }
	for name in names[..names.len - 1] {
		next := C.openat(parent, &char(name.str), flags)
		C.close(parent)
		if next < 0 { return error(upload_failed) }
		parent = next
	}
	return parent
}

// Rewalk the logical parent after the last host callback. Keep the
// original directory open through both publication and cleanup.
fn (sink UploadSink) publish_local(root string, names []string, parent i32, stage string,
	expected ?LocalIdentity, bytes i64) bool {
	current := landing_parent(root, names) or { return false }
	defer { C.close(current) }
	mut initial := C.stat{}
	mut now := C.stat{}
	mut stored := C.stat{}
	if C.fstat(current, &now) != 0 || C.fstat(parent, &initial) != 0 || now.st_dev != initial.st_dev
		|| now.st_ino != initial.st_ino || !journal_regular(sink.file.fd, true)
		|| C.fstat(sink.file.fd, &stored) != 0 || stored.st_size != bytes
		|| !journal_same(parent, stage, sink.file.fd) {
		return false
	}
	dst := names.last()
	if before := expected {
		mut target := C.stat{}
		if C.fstatat(parent, &char(dst.str), &target, C.AT_SYMLINK_NOFOLLOW) != 0
			|| u32(target.st_mode) & u32(C.S_IFMT) != u32(C.S_IFREG) || target.st_nlink != 1
			|| before.device != u64(target.st_dev) || before.inode != u64(target.st_ino)
			|| before.size != i64(target.st_size) {
			return false
		}
		return C.renameat(parent, &char(stage.str), parent, &char(dst.str)) == 0
	}
	return rename_recovery(parent, stage, dst)
}

fn land_local(root string, names []string, stage string, expected ?LocalIdentity,
	produce fn (UploadSink) i64) !Landing {
	parent := landing_parent(root, names)!
	defer { C.close(parent) }
	fd := C.openat(parent, &char(stage.str), C.O_EXCL | C.O_CREAT | C.O_WRONLY | C.O_NOFOLLOW | C.O_CLOEXEC, 0o600)
	if fd < 0 { return error(upload_failed) }
	sink := UploadSink{JournalFile{fd}}
	bytes := produce(sink)
	moved := bytes >= 0 && sink.publish_local(root, names, parent, stage, expected, bytes)
	// Never unlink an exchanged name. Keep a failed directory flush
	// separate from rename so a client will not repeat a successful PUT.
	finished := if moved {
		sync_recovery(parent)
	} else {
		journal_same(parent, stage, fd) && C.unlinkat(parent, &char(stage.str), 0) == 0
	}
	return Landing{moved, C.close(fd) == 0 && finished}
}
