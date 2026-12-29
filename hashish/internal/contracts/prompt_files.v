module contracts

// Offsets at the host boundary are UTF-16 code units. Both endpoints
// must coincide with scalar boundaries and refer to nonempty disjoint chips.
pub fn prompt_chip(previous int, start int, end int, units int, boundaries bool) bool
	ensures
		result == (boundaries && previous >= 0 && previous <= start && start < end &&
			end <= units && units <= 65536)
		!result || (previous < end && end <= 65536)
{
	return boundaries && previous >= 0 && previous <= start && start < end && end <= units && units <= 65536
}

// Return the next output length or -1. Avoid a potentially unbounded
// expansion from repeated argument lists, including quoted empty arguments.
pub fn prompt_fill_size(used int, extra int) int
	ensures
		(result >= 0) == (used >= 0 && used <= 262144 && extra >= 0 && extra <= 262144 - used)
		result == -1 || (result == used + extra && result >= used && result >= extra && result <= 262144)
{
	if used < 0 || used > 262144 || extra < 0 || extra > 262144 - used { return -1 }
	return used + extra
}

// Position zero denotes the beginning in a slice. A plain $0 contributes
// no argument. A length of -1 takes the rest.
pub fn prompt_slice(count int, position int, length int) (first int, end int)
	requires
		count >= 0 && count <= 1024
		position >= 0 && position <= 1025
		length >= -1 && length <= 1024
	ensures
		first >= 0 && first <= end && end <= count
		(position > 1 || first == 0) && (position <= 1 || first == position - 1 || first == count)
		(position <= count || first == count)
		(length >= 0 || end == count)
		(length < 0 || end - first <= length)
		(length < 0 || end == count || end - first == length)
{
	mut start := 0
	if position > 1 { start = position - 1 }
	if start > count { start = count }
	if length < 0 || length > count - start { return start, count }
	return start, start + length
}

// Filter by source before resolving a name clash. 0 hidden, 1 offered,
// 2 shadowed. A disabled source may never hide the other source.
pub fn prompt_candidate(project bool, project_enabled bool, user_enabled bool, seen bool) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == ((project && project_enabled) || (!project && user_enabled))
		result != 1 || !seen
		result != 2 || seen
{
	if (project && !project_enabled) || (!project && !user_enabled) { return 0 }
	return if seen { 2 } else { 1 }
}
