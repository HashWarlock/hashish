module contracts

// A client may take the user's terminal only after an authenticated
// connection. A stop or failed grant cannot be reversed by a later call.
pub fn tty_client_active(connected bool, valid bool, closing bool, stopped bool) bool
	ensures
		result == (connected && valid && !closing && !stopped)
{
	if closing || stopped { return false }
	return connected && valid
}

// Only the trusted keyboard supplies these events. 0 refuses, 1 sends
// text to the approved client, 2 directs it to a local consent prompt.
pub fn tty_client_input(active bool, phase int, length int, valid bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (active && valid && phase == 0 && length > 0 && length <= 65536)
		(result == 2) == (active && valid && phase == 1 && length > 0 && length <= 65536)
{
	if !active || !valid || length < 1 || length > 65536 { return 0 }
	if phase == 0 { return 1 }
	if phase == 1 { return 2 }
	return 0
}

pub fn tty_client_exit(code i64) i64
	ensures
		result >= 0 && result <= 255
		(code >= 0 && code <= 255) || result == 1
		code < 0 || code > 255 || result == code
{
	if code < 0 || code > 255 { return 1 }
	return code
}

// A TTY can report zero until the first resize. Negative and overlarge
// sizes must not reach the launcher or the prompt renderer.
pub fn tty_dimension(value int, horizontal bool) int
	ensures
		(result == 0) == (value < 0 || value > 9999)
		value != 0 || (horizontal && result == 80) || (!horizontal && result == 24)
		value < 1 || value > 9999 || result == value
		result >= 0 && result <= 9999
{
	if value < 0 || value > 9999 { return 0 }
	if value != 0 { return value }
	if horizontal { return 80 }
	return 24
}
