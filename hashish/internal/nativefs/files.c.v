module nativefs

import os

// The error path means no file was acquired. Once opened, always close and
// report both outcomes to the caller so it can clean up only its own file.
// V's open_file ignores the exclusive flag, so use C11 exclusive creation.
pub fn write_new(path string, body string) !(int, i32) {
	fp := os.vfopen(path, 'wbx')!
	written := C.fwrite(body.str, 1, uint(body.len), fp)
	closed := C.fclose(fp)
	return int(written), closed
}
