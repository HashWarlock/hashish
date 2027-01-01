module nativefs

#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

fn C.readlinkat(parent int, name &char, buffer &char, size uint) int

fn place_local(root string, names []string, create bool, data ?string, guard fn () bool) !Located {
	flags := C.O_DIRECTORY | C.O_RDONLY | C.O_CLOEXEC | C.O_NOFOLLOW | C.O_NONBLOCK
	mut fd := C.open(&char(root.str), flags)
	if fd < 0 { return error('Cannot open local directory') }
	defer { C.close(fd) }
	for i, name in names {
		if i + 1 == names.len {
			if contents := data {
				if !guard() { return error(upload_failed) }
				write_recovery_files(fd, [name], {
					name: contents
				})!
				return Located{ kind: 'created', count: names.len }
			}
		}
		mut info := C.stat{}
		if C.fstatat(fd, &char(name.str), &info, C.AT_SYMLINK_NOFOLLOW) != 0 {
			if C.errno != C.ENOENT { return error('Cannot inspect local path') }
			if !create { return Located{ kind: 'missing', count: i } }
			if !guard() || (C.mkdirat(fd, &char(name.str), 0o700) != 0 && C.errno != C.EEXIST) {
				return error('Cannot create local folder')
			}
		} else {
			kind := u32(info.st_mode) & u32(C.S_IFMT)
			if kind == u32(C.S_IFLNK) && !create && data == none {
				mut target := []u8{len: 4097}
				n := C.readlinkat(fd, &char(name.str), &char(target.data), uint(target.len))
				if n < 1 || n >= target.len { return error('Invalid local link') }
				return Located{ kind: 'link', count: i, link: target[..int(n)].bytestr() }
			}
			if kind == u32(C.S_IFREG) && info.st_nlink == 1 && i + 1 == names.len && info.st_size >= 0 {
				return Located{ kind: 'file', count: names.len, size: i64(info.st_size) }
			}
			if kind != u32(C.S_IFDIR) { return error('Invalid local path') }
		}
		next := C.openat(fd, &char(name.str), flags)
		if next < 0 { return error('Cannot open local directory') }
		C.close(fd)
		fd = next
	}
	return Located{ kind: 'folder', count: names.len }
}
