module nativefs

#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

// Read the timestamp from the same checked handle as the data.
// POSIX exposes different names for the fractional part on Darwin.
$if linux {
	#define hashish_mtime_ns(st) ((st)->st_mtim.tv_nsec)
} $else $if macos {
	#define hashish_mtime_ns(st) ((st)->st_mtimespec.tv_nsec)
} $else {
	#define hashish_mtime_ns(st) (0)
}

fn C.hashish_mtime_ns(st &C.stat) i64

fn C.openat(parent i32, path &char, flags i32, ...voidptr) i32
fn C.fstat(fd i32, buf &C.stat) i32

// The caller validates the path components first. Hold the current
// directory descriptor until the next open so a rename cannot redirect
// the walk through a symlink. Never block on a FIFO in a plugin folder.
fn C.lseek(fd int, offset i64, whence int) i64

fn local_read(root string, parts []string, maximum int, exact bool, expected ?LocalIdentity, offset i64) !LocalSnapshot {
	flags := C.O_RDONLY | C.O_CLOEXEC | C.O_NOFOLLOW | C.O_NONBLOCK
	mut fd := C.open(&char(root.str), flags | C.O_DIRECTORY)
	if fd < 0 { return error('Cannot open local directory') }
	defer { C.close(fd) }
	for i, part in parts {
		open_flags := if i + 1 == parts.len { flags } else { flags | C.O_DIRECTORY }
		next := C.openat(fd, &char(part.str), open_flags)
		if next < 0 { return error('Cannot open local file') }
		C.close(fd)
		fd = next
	}
	mut st := C.stat{}
	if C.fstat(fd, &st) != 0 || (u32(st.st_mode) & u32(C.S_IFMT)) != u32(C.S_IFREG)
		|| st.st_nlink != 1 || st.st_size < 0 {
		return error('Expected a regular local file')
	}
	id := LocalIdentity{ device: u64(st.st_dev), inode: u64(st.st_ino), size: i64(st.st_size) }
	if !exact {
		id.check_window(expected, offset, maximum)!
		if offset > 0 && C.lseek(fd, offset, C.SEEK_SET) != offset {
			return error('Cannot seek local file')
		}
	}
	capacity := if exact { id.checked_size(maximum, expected)! } else if id.size > 0 && id.size < maximum { int(id.size) } else { maximum }
	mut bytes := []u8{len: capacity}
	mut total := 0
	for total < capacity {
		count := C.read(fd, bytes[total..].data, uint(capacity - total))
		if count < 0 {
			if C.errno == C.EINTR { continue }
			return error('Cannot read local file')
		}
		if count == 0 { break }
		total += count
	}
	mut after := C.stat{}
	if C.fstat(fd, &after) != 0 || after.st_nlink != 1 || after.st_size != st.st_size
		|| after.st_mtime != st.st_mtime || after.st_ctime != st.st_ctime
		|| C.hashish_mtime_ns(&after) != C.hashish_mtime_ns(&st)
		|| (total < capacity && total != st.st_size - offset) {
		return error('Local file changed while reading')
	}
	if exact && total != capacity { return error('Local file changed while reading') }
	bytes.trim(total)
	ms := st.st_mtime * 1000 + C.hashish_mtime_ns(&st) / 1000000
	return LocalSnapshot{ file: id, data: bytes, mtime_ms: ms }
}
