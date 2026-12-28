module nativeprocess

import term.termios

#include <termios.h>
#include <unistd.h>

// Bind a single foreground stdin. Restore the exact flags, including
// nonstandard modes set by the caller, on orderly teardown.
pub struct ConsoleMode {
mut:
	saved termios.Termios
	taken bool
}

pub fn (mut c ConsoleMode) raw(enable bool) ! {
	if !enable {
		if c.taken && termios.set_state(0, c.saved) != 0 { return error('Console restore failed') }
		c.taken = false
		return
	}
	if c.taken || termios.tcgetattr(0, mut c.saved) != 0 { return error('Console unavailable') }
	mut t := c.saved
	t.c_iflag &= termios.invert(termios.flag(int(C.IGNBRK) | int(C.BRKINT) | int(C.PARMRK) |
		int(C.ISTRIP) | int(C.INLCR) | int(C.IGNCR) | int(C.ICRNL) | int(C.IXON)))
	t.c_lflag &= termios.invert(termios.flag(int(C.ECHO) | int(C.ECHONL) | int(C.ICANON) |
		int(C.ISIG) | int(C.IEXTEN)))
	t.c_oflag &= termios.invert(termios.flag(int(C.OPOST)))
	t.c_cflag &= termios.invert(termios.flag(int(C.CSIZE) | int(C.PARENB)))
	t.c_cflag |= termios.flag(int(C.CS8))
	t.c_cc[C.VMIN] = 1
	t.c_cc[C.VTIME] = 0
	if termios.set_state(0, t) != 0 { return error('Console unavailable') }
	c.taken = true
}
