module contracts

// 0 skip this frame, 1 keep just the location, 2 include a public excerpt.
// A rejected frame cannot consume a place or invoke a source provider.
pub fn wait_frame(own bool, path_bytes int, line int, kept int, source bool) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == (own && path_bytes > 0 && path_bytes <= 512 && line > 0 && kept >= 0 && kept < 3)
		result != 2 || source
		result != 1 || !source
		kept < 3 || result == 0
{
	if !own || path_bytes <= 0 || path_bytes > 512 || line <= 0 || kept < 0 || kept >= 3 {
		return 0
	}
	if source { return 2 }
	return 1
}

// Index is zero-based. Keep the first line and follow open brackets
// through at most four more lines.
pub fn wait_excerpt(bytes int, index int, depth int) bool
	ensures
		result == (bytes > 0 && bytes <= 1048576 && index >= 0 && index < 5 && (index == 0 || depth > 0))
		!result || index < 5
		index <= 0 || depth > 0 || !result
{
	return bytes > 0 && bytes <= 1048576 && index >= 0 && index < 5 && (index == 0 || depth > 0)
}

// A native V test suite owns one active case. A closing case releases
// its slot only after user cleanup and the timeout thread both finish.
pub fn wait_hook_allowed(running bool, closing bool, start bool) bool
	ensures
		result == (!closing && running != start)
		!closing || !result
		!result || !start || !running
{
	return !closing && running != start
}

// Capture only basename locations that belong to test code. Inspect at
// most the most recent 32 compiler frames and keep at most three.
pub fn wait_trace_frame(owned bool, safe bool, line i64, depth int, kept int) bool
	ensures
		result == (owned && safe && line > 0 && line <= 2147483647
			&& depth >= 0 && depth < 32 && kept >= 0 && kept < 3)
		!result || owned
		!result || line > 0
		!result || kept < 3
{
	return owned && safe && line > 0 && line <= 2147483647 && depth >= 0 && depth < 32 && kept >= 0 && kept < 3
}
