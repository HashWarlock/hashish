module nativefs

#include <poll.h>
#include <errno.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

#define hashish_notify_poll poll

struct C.pollfd {
	fd      i32
	events  i16
	revents i16
}

fn C.hashish_notify_poll(&C.pollfd, uint, i32) i32

fn wait_posix(sources []&Notification, ms int) !bool {
	mut fds := [64]C.pollfd{}
	for i, src in sources {
		fds[i] = C.pollfd{fd: src.fd, events: i16(C.POLLIN)}
	}
	n := C.hashish_notify_poll(&fds[0], u32(sources.len), ms)
	if n < 0 && C.errno != C.EINTR { return error(notify_error) }
	return n > 0
}

fn (mut n Notification) close_posix() {
	if n.fd >= 0 { C.close(n.fd) }
	if n.vnode >= 0 { C.close(n.vnode) }
	n.fd = -1
	n.vnode = -1
}

fn notify_posix(root string, parts []string, file bool) !&Notification {
	flags := C.O_RDONLY | C.O_CLOEXEC | C.O_NOFOLLOW | C.O_NONBLOCK
	mut fd := C.open(&char(root.str), flags | C.O_DIRECTORY)
	if fd < 0 { return error(notify_error) }
	defer { if fd >= 0 { C.close(fd) } }
	for i, name in parts {
		mode := if file && i == parts.len - 1 { flags } else { flags | C.O_DIRECTORY }
		next := C.openat(fd, &char(name.str), mode)
		if next < 0 { return error(notify_error) }
		C.close(fd)
		fd = next
	}
	mut info := C.stat{}
	want := if file { u32(C.S_IFREG) } else { u32(C.S_IFDIR) }
	if C.fstat(fd, &info) != 0 || u32(info.st_mode) & u32(C.S_IFMT) != want
		|| (file && info.st_nlink != 1) || info.st_ino == 0 { return error(notify_error) }
	identity := LocalIdentity{device: u64(info.st_dev), inode: u64(info.st_ino)}
	$if linux {
		if file { return error(notify_error) }
		return notify_linux(fd, identity)!
	} $else $if macos {
		n := notify_darwin(fd, identity, file)!
		fd = -1
		return n
	} $else {
		return error(notify_error)
	}
}
