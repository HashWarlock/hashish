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
fn list_under(root string, parts []string, include fn (string) bool, limit int, browse bool, links bool,
	more fn () bool, record ?fn (string, bool)) !map[string]LocalEntry {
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
	mut sizes := map[string]LocalEntry{}
	for {
		C.errno = 0
		entry := C.readdir(dir)
		if isnil(entry) {
			if C.errno != 0 { return error('Cannot list local directory') }
			break
		}
		name := unsafe { tos_clone(&u8(&entry.d_name[0])) }
		if name in ['.', '..'] { continue }
		if !more() { break }
		if !include(name) {
			if record != none { record('', false) }
			continue
		}
		if sizes.len >= limit || name in sizes { return error('Invalid local file set') }
		mut st := C.stat{}
		if C.fstatat(fd, &char(name.str), &st, C.AT_SYMLINK_NOFOLLOW) != 0 {
			return error('Cannot inspect local file')
		}
		kind := u32(st.st_mode) & u32(C.S_IFMT)
		if browse && kind == u32(C.S_IFDIR) {
			sizes[name] = LocalEntry{ folder: true }
		} else if kind == u32(C.S_IFREG) && st.st_nlink == 1 && st.st_size >= 0 {
			sizes[name] = LocalEntry{ size: u64(st.st_size) }
		} else if links && kind == u32(C.S_IFLNK) {
			sizes[name] = LocalEntry{ link: true }
		} else if !browse {
			return error('Expected a regular local file')
		}
		if record != none { scanned(name, sizes, record) }
	}
	return sizes
}
