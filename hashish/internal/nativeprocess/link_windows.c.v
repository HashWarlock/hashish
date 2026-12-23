module nativeprocess

import time

#include <windows.h>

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
