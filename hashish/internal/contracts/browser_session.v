module contracts

pub fn browser_start(active bool, width int, height int, bound bool) bool
	ensures
		result == (active && bound && width >= 240 && width <= 4096 && height >= 240 && height <= 4096)
		!result || (width * height > 0 && width * height <= 16777216)
{
	return active && bound && width >= 240 && width <= 4096 && height >= 240 && height <= 4096
}

pub fn browser_send(active bool, closed bool, busy bool, known bool, valid bool, n int) bool
	ensures
		result == (active && !closed && !busy && known && valid && n >= 0 && n < 4096)
		!result || (!closed && !busy && valid)
		!result || (n + 1 <= 4096 && n + 1 > n)
{
	return active && !closed && !busy && known && valid && n >= 0 && n < 4096
}

pub fn browser_return(active bool, closed bool, same bool, ok bool, bytes int, events int) bool
	ensures
		result == (active && !closed && same && ok && bytes >= 0 && bytes <= 16384
			&& events >= 0 && events <= 64)
		!result || (same && active && !closed)
{
	return active && !closed && same && ok && bytes >= 0 && bytes <= 16384 && events >= 0 && events <= 64
}

// A caller closing an active page delegates disposal to the in-flight call.
// A failed disposal may be retried without reopening the page.
pub fn browser_cleanup(closed bool, active bool, disposed bool, disposing bool) bool
	ensures
		result == (closed && !active && !disposed && !disposing)
		!result || (closed && !disposed)
{
	return closed && !active && !disposed && !disposing
}
