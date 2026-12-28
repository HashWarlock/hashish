module nativefs

#include <sys/file.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>

@[noinit]
pub struct ServiceLock {
	fd i32
pub:
	held bool
}

pub fn check_service_dir(path string) ! {
	mut st := C.stat{}
	if C.lstat(&char(path.str), &st) != 0 || u32(st.st_mode) & u32(C.S_IFMT) != u32(C.S_IFDIR)
		|| st.st_uid != u32(C.geteuid()) || u32(st.st_mode) & 0o077 != 0 {
		return error('Expected a private service directory')
	}
}

// A busy lock is a normal observation. Never interpret other OS errors
// as a live server or permission to launch another instance.
pub fn try_service_lock(path string) !ServiceLock {
	fd := C.open(&char(path.str), C.O_RDONLY | C.O_CREAT | C.O_NONBLOCK | C.O_CLOEXEC | C.O_NOFOLLOW, 0o600)
	if fd < 0 { return error('Cannot open service lock') }
	if journal_regular(fd, true) {
		if C.flock(fd, C.LOCK_EX | C.LOCK_NB) == 0 {
			return ServiceLock{fd, true}
		}
		if C.errno == C.EWOULDBLOCK {
			C.close(fd)
			return ServiceLock{-1, false}
		}
	}
	C.close(fd)
	return error('Cannot lock service state')
}

pub fn (guard ServiceLock) release() {
	if guard.held { C.close(guard.fd) }
}
