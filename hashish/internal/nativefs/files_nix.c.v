module nativefs

// Create with private permissions from the first byte, independent of umask.
pub fn write_private(path string, body string) !(int, i32) {
	fd := C.open(&char(path.str), C.O_WRONLY | C.O_CREAT | C.O_EXCL | C.O_CLOEXEC, 0o600)
	if fd < 0 {
		return error('Cannot create private file')
	}
	written := C.write(fd, body.str, uint(body.len))
	closed := C.close(fd)
	return int(written), closed
}
