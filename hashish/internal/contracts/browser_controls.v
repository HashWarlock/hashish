module contracts

// Each browser reserves an entire gesture before sending the first input.
// Close is outside this quota and always remains available.
pub fn browser_reserve(number int, cost int) bool
	ensures
		result == (number >= 0 && cost >= 1 && cost <= 22 && number <= 4096 - cost)
		!result || (number + cost > number && number + cost <= 4096)
{
	return number >= 0 && cost >= 1 && cost <= 22 && number <= 4096 - cost
}

pub fn browser_dispatch(active bool, closed bool, busy bool, aborted bool, n int) bool
	ensures
		result == (active && !closed && busy && !aborted && n >= 0 && n < 4096)
		!result || (busy && n + 1 <= 4096)
{
	return active && !closed && busy && !aborted && n >= 0 && n < 4096
}

// Never reuse an uncertain device configuration or a partially completed
// input. A new context starts with no held button or finger.
pub fn browser_retire(closed bool, changed bool, completed bool) bool
	ensures
		result == (closed || (changed && !completed))
		!closed || result
		!changed || completed || result
{
	return closed || (changed && !completed)
}

pub fn browser_history(index int, count int, local bool) bool
	ensures
		result == (local && index >= 0 && index < count && count <= 128)
		!result || (index < 128 && count > 0)
{
	return local && index >= 0 && index < count && count <= 128
}

pub fn browser_motion(touch bool, phone bool, visible bool, held bool, budget bool) bool
	ensures
		result == (budget && visible && (!touch || (phone && !held)))
		!result || !touch || phone
		!result || !held || !touch
{
	return budget && visible && (!touch || (phone && !held))
}

// Indices match both input streams. Only the mouse approaches before
// pressing. Ten intermediate moves end at the requested destination.
// 0 invalid, 1 approach, 2 down, 3 move, 4 up.
pub fn browser_phase(touch bool, i int) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (i < -1 || i > 11 || (touch && i == -1))
		(result == 1) == (!touch && i == -1)
		(result == 2) == (i == 0)
		(result == 3) == (i > 0 && i <= 10)
		(result == 4) == (i == 11)
{
	if i < -1 || i > 11 { return 0 }
	if i == -1 {
		if touch { return 0 }
		return 1
	}
	if i == 0 { return 2 }
	if i == 11 { return 4 }
	return 3
}

// Reserve the last request for release, even for a held-drag observer.
pub fn browser_observe(ended bool, observations int, n int) bool
	ensures
		result == (!ended && observations >= 0 && observations < 8 && n >= 0 && n <= 4094)
		!result || (n + 2 <= 4096 && observations + 1 <= 8)
{
	return !ended && observations >= 0 && observations < 8 && n >= 0 && n <= 4094
}

pub fn browser_settled(found bool, animations int, opaque bool, hit bool) bool
	ensures
		result == (found && animations == 0 && opaque && hit)
		!result || (hit && found)
{
	return found && animations == 0 && opaque && hit
}

// One initial probe and up to 499 retries. A late result cannot pass.
pub fn browser_probe(ready bool, elapsed i64, attempt int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (ready && elapsed >= 0 && elapsed < 8000 && attempt >= 0 && attempt < 500)
		(result == 2) == (!ready && elapsed >= 0 && elapsed < 8000 && attempt >= 0 && attempt < 499)
{
	if elapsed < 0 || elapsed >= 8000 || attempt < 0 || attempt >= 500 { return 0 }
	if ready { return 1 }
	if attempt == 499 { return 0 }
	return 2
}

// Chromium and Pi use four independent modifier bits in this order.
pub fn browser_modifiers(alt bool, ctrl bool, meta bool, shift bool) int
	ensures
		result >= 0 && result <= 15
		(result >= 8) == shift
		(result == 0) == (!alt && !ctrl && !meta && !shift)
		(result == 2) == (!alt && ctrl && !meta && !shift)
		(result == 4) == (!alt && !ctrl && meta && !shift)
		(result == 15) == (alt && ctrl && meta && shift)
{
	mut bits := 0
	if alt { bits += 1 }
	if ctrl { bits += 2 }
	if meta { bits += 4 }
	if shift { bits += 8 }
	return bits
}

pub fn browser_key_allowed(code int, modifiers int, erase bool) bool
	ensures
		result == ((code == 8 || code == 9 || code == 13 || code == 27 || (code >= 33 && code <= 40)
			|| code == 46 || (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || code == 187)
			&& modifiers >= 0 && modifiers <= 15 && erase == (code == 8))
		!result || (code > 0 && code <= 187 && (erase || code != 8))
{
	return (code == 8 || code == 9 || code == 13 || code == 27 || (code >= 33 && code <= 40)
		|| code == 46 || (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || code == 187)
		&& modifiers >= 0 && modifiers <= 15 && erase == (code == 8)
}

pub fn browser_accessible(count int, fields int, bytes int) bool
	ensures
		result == (count >= 0 && count <= 256 && fields == count * 4 && bytes >= 2 && bytes <= 16384)
		!result || (fields >= 0 && fields <= 1024)
{
	return count >= 0 && count <= 256 && fields == count * 4 && bytes >= 2 && bytes <= 16384
}

// The source must be present for visibility, focus or any reported data.
pub fn browser_element(found bool, visible bool, focused bool, disabled bool, bytes int) bool
	ensures
		result == (bytes >= 0 && bytes <= 16384 && (found || (!visible && !focused && !disabled && bytes == 0)))
		!result || found || bytes == 0
{
	return bytes >= 0 && bytes <= 16384 && (found || (!visible && !focused && !disabled && bytes == 0))
}

pub fn browser_step(index int, count int, forward bool) bool
	ensures
		result == (index >= 0 && index < count && count <= 128 && ((forward && index < count - 1) || (!forward && index > 0)))
		!result || !forward || (index + 1 < count && index + 1 > 0)
		!result || forward || index - 1 >= 0
{
	if !browser_history(index, count, true) { return false }
	if forward { return index < count - 1 }
	return index > 0
}

pub fn browser_wheel(width int, height int, x int, y int, dx int, dy int) bool
	ensures
		result == (width >= 240 && width <= 4096 && height >= 240 && height <= 4096 && x >= 0 && x < width && y >= 0 && y < height && dx >= -4096 && dx <= 4096 && dy >= -4096 && dy <= 4096 && (dx != 0 || dy != 0))
{
	return width >= 240 && width <= 4096 && height >= 240 && height <= 4096
		&& x >= 0 && x < width && y >= 0 && y < height
		&& dx >= -4096 && dx <= 4096 && dy >= -4096 && dy <= 4096 && (dx != 0 || dy != 0)
}
