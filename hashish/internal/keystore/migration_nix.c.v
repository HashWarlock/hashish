module keystore

import time

#include <sys/file.h>
#include <fcntl.h>
#include <unistd.h>

fn C.flock(i32, i32) i32

// Lock the existing private directory, not the file that will be unlinked.
// An OS-managed descriptor leaves no lock or credential file after a crash.
pub struct MigrationGuard {
	fd i32 = -1
}

pub fn lock_migration(directory string) !MigrationGuard {
	fd := C.open(&char(directory.str), C.O_RDONLY | C.O_DIRECTORY | C.O_CLOEXEC | C.O_NOFOLLOW, 0)
	if fd < 0 { return error('Cannot open the legacy session directory') }
	for _ in 0 .. 250 {
		if C.flock(fd, C.LOCK_EX | C.LOCK_NB) == 0 { return MigrationGuard{fd} }
		time.sleep(20 * time.millisecond)
	}
	C.close(fd)
	return error('Cannot lock the legacy session directory')
}

fn vault_lock(directory string, _ string) !MigrationGuard {
	return lock_migration(directory)!
}

pub fn (guard MigrationGuard) release() {
	if guard.fd >= 0 { C.close(guard.fd) }
}
