module nativefs

#include <sys/inotify.h>

fn C.inotify_init1(flags int) int
fn C.inotify_add_watch(fd int, path &char, mask u32) int

// Bind to the already validated open directory, never a second path
// lookup. Each queue has just one watch, so recycled IDs cannot collide.
fn notify_linux(dir int, identity LocalIdentity) !&Notification {
	fd := C.inotify_init1(C.IN_CLOEXEC | C.IN_NONBLOCK)
	if fd < 0 { return error(notify_error) }
	path := '/proc/self/fd/' + dir.str()
	mask := u32(C.IN_ONLYDIR | C.IN_DELETE_SELF | C.IN_MOVE_SELF | C.IN_MODIFY
		| C.IN_ATTRIB | C.IN_CREATE | C.IN_DELETE | C.IN_MOVED_FROM | C.IN_MOVED_TO | C.IN_CLOSE_WRITE)
	if C.inotify_add_watch(fd, &char(path.str), mask) < 0 {
		C.close(fd)
		return error(notify_error)
	}
	return &Notification{fd: fd, identity: identity}
}

fn (mut n Notification) take_linux() !NativeChange {
	// The four native-endian u32 words are wd, mask, cookie, name
	// capacity. Kernel records are padded and never split across reads.
	mut words := [4096]u32{}
	count := C.read(n.fd, &words[0], sizeof(words))
	if count < 0 && C.errno in [C.EAGAIN, C.EWOULDBLOCK, C.EINTR] { return NativeChange{} }
	if count <= 0 || count % 4 != 0 { return error(notify_error) }
	mut at := 0
	mut names := []string{}
	mut unknown := false
	for at < count / 4 {
		if count / 4 - at < 4 { return error(notify_error) }
		mask := words[at + 1]
		size := words[at + 3]
		at += 4
		if size > u32(count - at * 4) || size % 4 != 0 || mask & u32(C.IN_Q_OVERFLOW) != 0 {
			return error(notify_error)
		}
		if mask & u32(C.IN_MOVE_SELF | C.IN_DELETE_SELF | C.IN_IGNORED | C.IN_UNMOUNT) != 0 {
			return NativeChange{gone: true}
		}
		if size == 0 {
			unknown = true
		} else {
			bytes := unsafe { (&u8(&words[at])).vbytes(int(size)) }
			end := bytes.index(0)
			if end <= 0 { return error(notify_error) }
			name := bytes[..end].bytestr()
			if name !in names { names << name }
		}
		at += int(size / 4)
	}
	return NativeChange{unknown: unknown, names: names}
}
