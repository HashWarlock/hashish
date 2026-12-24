module contracts

// Durable accepts stop and length as terminal answers. A length stop
// without text is a usage receipt only. It cannot retract a saved prefix.
pub fn completion_text(reason string, size int, output int, valid bool) bool
	ensures
		result == ((reason == 'stop' || reason == 'length')
			&& output >= 0 && output <= 10000000
			&& ((size > 0 && size <= 4096 && valid) || (reason == 'length' && size == 0 && output == 0)))
{
	if reason != 'length' && reason != 'stop' { return false }
	if output < 0 || output > 10000000 { return false }
	if size == 0 { return reason == 'length' && output == 0 }
	return valid && size > 0 && size <= 4096
}

// The inclusive prompt count already contains cached reads. An absent
// window disables this advisory. No branch grants another request.
pub fn completion_overflow(reason string, input int, output int, window int) bool
	ensures
		result == (window >= 1 && window <= 10000000 && input >= 0 && input <= 10000000
			&& output >= 0 && output <= 10000000
			&& ((reason == 'stop' && input > window)
				|| (reason == 'length' && output == 0 && input * 100 >= window * 99)))
{
	if window < 1 || window > 10000000 || input < 0 || input > 10000000 || output < 0
		|| output > 10000000 { return false }
	if reason == 'stop' { return input > window }
	return reason == 'length' && output == 0 && input * 100 >= window * 99
}
