module contracts

// 0 refuses the version, 1 passes it through, 2 uses an explicit
// adapter. Readers and contributors use the same direction test.
pub fn registry_version(provided i64, requested i64, adapter bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (provided == requested && requested >= 1 && requested <= 9007199254740991)
		(result == 2) == (adapter && requested >= 1 && provided > requested && provided <= 9007199254740991)
		requested <= provided || result == 0
{
	if requested < 1 || provided < requested || provided > 9007199254740991 { return 0 }
	if provided == requested { return 1 }
	if adapter { return 2 }
	return 0
}

// A stale contribution handle must never withdraw a replacement at
// the same logical name. The host issues strictly positive identities.
pub fn registry_remove(current i64, requested i64, closed bool) bool
	ensures
		result == (!closed && requested > 0 && requested == current)
		!result || current > 0
{
	return !closed && requested > 0 && current == requested
}

// The table is already in plugin/type order. Only the first live,
// compatible contributor may take the key.
pub fn registry_take(occupied bool, route int, failed bool) bool
	ensures
		result == (!occupied && !failed && (route == 1 || route == 2))
		!result || !occupied
{
	return !occupied && !failed && (route == 1 || route == 2)
}

// A last good value has no authority once the provider changes or
// an input used by that value retires, including a transitive input.
pub fn registry_keep(available bool, changed bool, used bool) bool
	ensures
		result == (available && !changed && !used)
		!used || !result
{
	return available && !changed && !used
}

// Only a new episode is reportable. A successful computation resets
// the episode even when the next failure has the same message.
pub fn registry_episode(was bool, active bool) bool
	ensures
		result == (active && !was)
{
	return active && !was
}

// Every prepared update must pass before the first write is installed.
pub fn live_accept(closed bool, running bool, same_host bool, writable bool, count int) bool
	ensures
		result == (!closed && !running && same_host && writable && count > 0 && count <= 256)
		!result || (!running && !closed && same_host && writable)
{
	if closed || running || !same_host || !writable { return false }
	return count > 0 && count <= 256
}

// Delivery decisions for one observer at the end of a batch. 0 means
// no callback, 1 a value (including healing), 2 a first failure.
pub fn live_delivery(attached bool, complete bool, failed bool, previous_failure bool, same bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (attached && complete && !failed && (previous_failure || !same))
		(result == 2) == (attached && complete && failed && !previous_failure)
		(attached && complete) || result == 0
{
	if !attached || !complete { return 0 }
	if failed {
		if previous_failure { return 0 }
		return 2
	}
	if previous_failure || !same { return 1 }
	return 0
}
