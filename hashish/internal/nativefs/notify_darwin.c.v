module nativefs

#include <sys/event.h>
#include <sys/time.h>
#define hashish_notify_kevent kevent

// Use the host's kevent layout and EV_SET from the SDK. A queue is
// created before returning so the first write after registration is seen.
struct C.kevent {
mut:
	ident  uint
	filter i16
	flags  u16
	fflags u32
	data   int
	udata  voidptr
}

fn C.kqueue() i32
fn C.hashish_notify_kevent(i32, voidptr, i32, voidptr, i32, voidptr) i32
fn C.EV_SET(voidptr, uint, i16, u16, u32, C.ptrdiff_t, voidptr)

fn notify_darwin(fd int, identity LocalIdentity, file bool) !&Notification {
	q := C.kqueue()
	if q < 0 { return error(notify_error) }
	mask := u32(C.NOTE_DELETE | C.NOTE_RENAME | C.NOTE_REVOKE | C.NOTE_WRITE
		| C.NOTE_EXTEND | C.NOTE_ATTRIB | C.NOTE_LINK)
	mut event := C.kevent{}
	C.EV_SET(&event, u32(fd), i16(C.EVFILT_VNODE), u16(C.EV_ADD | C.EV_CLEAR), mask, 0, unsafe { nil })
	if C.fcntl(q, C.F_SETFD, C.FD_CLOEXEC) < 0
		|| C.hashish_notify_kevent(q, &event, 1, unsafe { nil }, 0, unsafe { nil }) < 0 {
		C.close(q)
		return error(notify_error)
	}
	return &Notification{identity: identity, file: file, fd: q, vnode: fd}
}

fn (mut n Notification) take_darwin() !NativeChange {
	mut event := C.kevent{}
	zero := C.timespec{}
	count := C.hashish_notify_kevent(n.fd, unsafe { nil }, 0, &event, 1, &zero)
	if count == 0 || (count < 0 && C.errno == C.EINTR) { return NativeChange{} }
	if count < 0 || event.flags & u16(C.EV_ERROR) != 0 {
		if n.file { return NativeChange{unknown: true} }
		return error(notify_error)
	}
	if event.fflags & u32(C.NOTE_DELETE | C.NOTE_RENAME | C.NOTE_REVOKE) != 0 {
		return NativeChange{gone: true}
	}
	return NativeChange{unknown: true}
}
