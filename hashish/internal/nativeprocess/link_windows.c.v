module nativeprocess

import time

#include <windows.h>

fn write_link_line(handle voidptr, line string) int {
	if isnil(handle) || line.len < 1 || line.len > 512 { return -1 }
	mut n := u32(0)
	if !C.WriteFile(handle, line.str, u32(line.len), voidptr(&n), unsafe { nil }) { return -1 }
	return int(n)
}

fn (p &RoomProcess) write_link(line string) int {
	return write_link_line(p.input, line)
}

pub fn write_follow_summary(line string) int {
	return write_link_line(C.GetStdHandle(C.STD_OUTPUT_HANDLE), line)
}

// Link clients spawn the CLI with redirected pipes. Preserve EOF separately
// from idle so the caller can run timers without leaving ReadFile blocked.
pub fn link_input() !(string, bool) {
	pipe := C.GetStdHandle(C.STD_INPUT_HANDLE)
	mut available := C.DWORD(0)
	if !C.PeekNamedPipe(pipe, 0, 0, 0, &available, 0) {
		if C.GetLastError() == C.ERROR_BROKEN_PIPE { return '', true }
		return error('Link pipe unavailable')
	}
	if available == 0 {
		time.sleep(20 * time.millisecond)
		return '', false
	}
	mut data := []u8{len: int_min(4096, int(available))}
	mut size := C.DWORD(0)
	if !C.ReadFile(pipe, data.data, C.DWORD(data.len), &size, 0) {
		return error('Link read failed')
	}
	return data[..int(size)].bytestr(), size == 0
}

// Only one request at a time on a private 64 KiB input pipe. The next
// frame follows a matching reply. Never retry a short or failed write.
pub fn (p &RoomProcess) send_frame(line string) bool {
	if isnil(p.input) || line.len < 2 || line.len > 4096 { return false }
	mut n := u32(0)
	return C.WriteFile(p.input, line.str, u32(line.len), voidptr(&n), unsafe { nil }) && n == line.len
}
