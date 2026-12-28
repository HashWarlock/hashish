module nativeprocess

#include <windows.h>

pub struct ConsoleMode {
mut:
	input           voidptr
	output          voidptr
	original_input  u32
	original_output u32
	taken           bool
}

pub fn (mut c ConsoleMode) raw(enable bool) ! {
	if !enable {
		if !c.taken { return }
		i := C.SetConsoleMode(c.input, c.original_input)
		o := C.SetConsoleMode(c.output, c.original_output)
		if !i || !o { return error('Console restore failed') }
		c.taken = false
		return
	}
	if c.taken { return error('Console unavailable') }
	input := C.GetStdHandle(u32(C.STD_INPUT_HANDLE))
	output := C.GetStdHandle(u32(C.STD_OUTPUT_HANDLE))
	mut i, mut o := C.DWORD(0), C.DWORD(0)
	if !C.GetConsoleMode(input, &i) || !C.GetConsoleMode(output, &o) {
		return error('Console unavailable')
	}
	c.input = input
	c.output = output
	c.original_input = u32(i)
	c.original_output = u32(o)
	modes := u32(C.ENABLE_ECHO_INPUT) | u32(C.ENABLE_LINE_INPUT) | u32(C.ENABLE_PROCESSED_INPUT)
	if !C.SetConsoleMode(input, (u32(i) & ~modes) | u32(0x0200)) {
		return error('Console unavailable')
	}
	c.taken = true
	if !C.SetConsoleMode(output, u32(o) | u32(0x0005)) {
		c.raw(false)!
		return error('Console unavailable')
	}
}
