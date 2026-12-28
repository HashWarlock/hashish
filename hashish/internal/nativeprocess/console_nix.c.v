module nativeprocess

import term.termios

#include <termios.h>
#include <sys/ioctl.h>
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
		if !c.taken { return }
		if termios.set_state(0, c.saved) != 0 { return error('Console restore failed') }
		c.taken = false
		$if macos {
			// XNU tty.c sets PENDIN when TIOCSETA restores ICANON.
			// FIONREAD calls ttnread to process any queued input in the
			// restored mode without consuming it or flushing typeahead.
			if c.saved.c_lflag & termios.flag(int(C.ICANON) | int(C.PENDIN)) == termios.flag(int(C.ICANON)) {
				mut queued := i32(0)
				if termios.ioctl(0, u64(C.FIONREAD), &queued) != 0 {
					return error('Console input restore failed')
				}
			}
		}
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
