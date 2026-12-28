module contracts

// A machine reference is usable only while the current room member
// holds Work on that live reference and the operation is approved.
pub fn env_lease(member bool, live bool, machine bool, work bool, approved bool,
	generation i64, now i64, until i64) bool
	ensures
		result == (member && live && machine && work && approved && generation > 0
			&& now >= 0 && now < until)
		!result || (work && approved && generation > 0)
		now < until || !result
{
	if !member || !live || !machine || !work || !approved { return false }
	return generation > 0 && now >= 0 && now < until
}

// Recheck the original lease and the mounted directory before delivering
// bytes. Refreshes may shorten the lease. Reload cannot revive an old one.
pub fn env_current(allowed bool, same_root bool, held i64, current i64, start i64,
	until i64, now i64) bool
	ensures
		result == (allowed && same_root && held > 0 && current == held
			&& start >= 0 && now >= start && now < until)
		!result || (current == held && same_root)
		!result || now < until
{
	if !allowed || !same_root || held <= 0 || current != held { return false }
	return start >= 0 && now >= start && now < until
}

// A link may resolve to a target inside the selected directory. A
// no-follow open refuses the last link even if its target is local.
pub fn env_path(valid bool, inside bool, link bool, follow bool, regular bool) bool
	ensures
		result == (valid && inside && (!link || follow) && regular)
		inside || !result
		!link || follow || !result
{
	if !valid || !inside || !regular { return false }
	return !link || follow
}

// -2 abort, -1 invalid, otherwise a byte count entirely inside the file.
// Offsets past EOF read zero without adding the caller's offset and length.
pub fn env_read(closed bool, aborted bool, size int, offset i64, length i64) int
	ensures
		result >= -2 && result <= 16777216
		(result == -2) == aborted
		(result == -1) == (!aborted && (closed || size < 0 || size > 16777216
			|| offset < 0 || offset > 9007199254740991 || length < 0 || length > 9007199254740991))
		result <= 0 || (offset >= 0 && result <= length && i64(result) <= i64(size) - offset)
		result < 0 || offset < size || result == 0
		result < 0 || offset >= size || result == length || i64(result) == i64(size) - offset
{
	if aborted { return -2 }
	if closed || size < 0 || size > 16777216 || offset < 0 || offset > 9007199254740991
		|| length < 0 || length > 9007199254740991 { return -1 }
	if offset >= size { return 0 }
	left := i64(size) - offset
	if length > left { return int(left) }
	return int(length)
}

pub fn env_lines(closed bool, start i64, end i64) bool
	ensures
		result == (!closed && start >= 0 && start < end && end <= 9007199254740991)
{
	return !closed && start >= 0 && end > start && end <= 9007199254740991
}

// A directory page is bounded by both caller capacity and remaining
// names. Missing entries can reduce the count further.
pub fn env_page(closed bool, asked int, left int) int
	ensures
		(result == -1) == (closed || asked < 1 || left < 0)
		result >= -1
		result < 0 || (result <= left && result <= asked && (result == left || result == asked))
{
	if closed || asked < 1 || left < 0 { return -1 }
	if left < asked { return left }
	return asked
}

pub fn env_include(hidden bool, show_hidden bool, excluded bool, git bool, ignored bool) bool
	ensures
		result == ((!hidden || show_hidden) && !excluded && !git && !ignored)
		!git || !result
{
	if excluded || git || ignored { return false }
	return show_hidden || !hidden
}

// Only discovering another admissible item can truncate an exact fit.
pub fn env_list(remaining int, bytes int, path_len int, expired bool) bool
	ensures
		result == (!expired && remaining > 0 && path_len > 0 && bytes >= 3 && path_len <= bytes - 2)
		!result || (remaining > 0 && path_len <= bytes - 2)
{
	if expired || remaining <= 0 || bytes < 3 || path_len <= 0 { return false }
	return path_len <= bytes - 2
}

// -1 means last event is a failure, 0 silent, 1 report changed paths.
// Stop is terminal even if a pending poll observes new changes.
pub fn env_watch(stopped bool, allowed bool, budget bool, changed bool) int
	ensures
		(result == -1) == (!stopped && (!allowed || !budget))
		(result == 1) == (!stopped && allowed && budget && changed)
		(result == 0) == (stopped || (allowed && budget && !changed))
{
	if stopped { return 0 }
	if !allowed || !budget { return -1 }
	if changed { return 1 }
	return 0
}

// Shell text and exact argv are distinct capabilities. The executable
// always comes from the selected host's registry.
pub fn env_spawn(held bool, mapped bool, valid bool, shell bool, shell_granted bool, count int) bool
	ensures
		result == (held && mapped && valid && (!shell || shell_granted)
			&& count > 0 && count <= 256)
		!result || (held && mapped)
		!shell || !result || shell_granted
{
	if !held || !mapped || !valid || count <= 0 || count > 256 { return false }
	return !shell || shell_granted
}

// A poll returns a stream only when the lease still holds. Explicit
// cancellation wins over a simultaneous timeout. No output after loss.
pub fn env_poll(closed bool, aborted bool, current bool, elapsed i64, timeout i64) int
	ensures
		result >= -4 && result <= 0
		(result == -4) == closed
		(result == -3) == (!closed && aborted)
		(result == -2) == (!closed && !aborted && !current)
		(result == -1) == (!closed && !aborted && current && (elapsed < 0 || elapsed >= timeout))
		(result == 0) == (!closed && !aborted && current && elapsed >= 0 && elapsed < timeout)
{
	if closed { return -4 }
	if aborted { return -3 }
	if !current { return -2 }
	if elapsed < 0 || elapsed >= timeout { return -1 }
	return 0
}

// Only the local machine can wait for a replacement entry. A held
// reference is checked again after every wait and before opening it.
pub fn env_lookup(local bool, loading bool, eligible bool, cancelled bool) int
	ensures
		(result == -2) == cancelled
		(result == -1) == (!cancelled && (!eligible || (loading && !local)))
		(result == 0) == (!cancelled && eligible && loading && local)
		(result == 1) == (!cancelled && eligible && !loading)
{
	if cancelled { return -2 }
	if !eligible { return -1 }
	if !loading { return 1 }
	if !local { return -1 }
	return 0
}

// Keep the exact raw output, including partial lines. A complete final
// newline adds no phantom extra line. Stop on an invalid or overflowed cap.
pub fn env_spill(bytes int, lines int, partial bool, max_bytes int, max_lines int) int
	ensures
		(result == -1) == (bytes < 0 || lines < 0 || bytes > 16777216 || lines > bytes
			|| max_bytes < 0 || max_lines < 0)
		result < 0 || (result == 1) == (bytes > max_bytes || lines > max_lines
			|| (partial && lines == max_lines))
		result >= -1 && result <= 1
{
	if bytes < 0 || lines < 0 || bytes > 16777216 || lines > bytes || max_bytes < 0
		|| max_lines < 0 { return -1 }
	if bytes > max_bytes || lines > max_lines || (partial && lines == max_lines) { return 1 }
	return 0
}

pub fn env_resize(size i64, extra i64) bool
	ensures
		result == (size >= 0 && size <= 16777216 && extra >= 0 && extra <= 16777216 - size)
		!result || size + extra <= 16777216
{
	if size < 0 || size > 16777216 || extra < 0 { return false }
	return extra <= 16777216 - size
}
