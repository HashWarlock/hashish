module nativefs

#include <dirent.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

fn C.fdopendir(fd i32) voidptr
fn C.readdir(dir voidptr) &C.dirent
fn C.fstatat(parent i32, path &char, buf &C.stat, flags i32) i32

// As for read_under, the caller validates the path components. Never
// resolve a new path string for a subdirectory or an entry's metadata.
pub fn regular_sizes_under(root string, parts []string, include fn (string) bool, limit int) !map[string]u64 {
	flags := C.O_RDONLY | C.O_CLOEXEC | C.O_DIRECTORY | C.O_NOFOLLOW | C.O_NONBLOCK
	mut fd := C.open(&char(root.str), flags)
	if fd < 0 { return error('Cannot open local directory') }
	for part in parts {
		next := C.openat(fd, &char(part.str), flags)
		C.close(fd)
		if next < 0 { return error('Cannot open local directory') }
		fd = next
	}
	dir := C.fdopendir(fd)
	if isnil(dir) {
		C.close(fd)
		return error('Cannot list local directory')
	}
	defer { C.closedir(dir) } // closes fd too
	mut sizes := map[string]u64{}
	for {
		C.errno = 0
		entry := C.readdir(dir)
		if isnil(entry) {
			if C.errno != 0 { return error('Cannot list local directory') }
			break
		}
		name := unsafe { tos_clone(&u8(&entry.d_name[0])) }
		if name in ['.', '..'] || !include(name) { continue }
		if sizes.len >= limit || name in sizes { return error('Invalid local file set') }
		mut st := C.stat{}
		if C.fstatat(fd, &char(name.str), &st, C.AT_SYMLINK_NOFOLLOW) != 0
			|| (u32(st.st_mode) & u32(C.S_IFMT)) != u32(C.S_IFREG)
			|| st.st_nlink != 1 || st.st_size < 0 {
			return error('Expected a regular local file')
		}
		sizes[name] = u64(st.st_size)
	}
	return sizes
}
