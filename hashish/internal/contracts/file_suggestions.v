module contracts

// A typed path has exactly one origin. 0 skips the source entirely, 1
// searches locally, 2 searches another place and 3 completes a path.
pub fn file_source_mode(other bool, path bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (path && other)
		(result == 1) == (!path && !other)
		(result == 2) == (!path && other)
		(result == 3) == (path && !other)
{
	if path { return if other { 0 } else { 3 } }
	return if other { 2 } else { 1 }
}

// 0 refuses the result, 1 means a confirmed absence, 2 permits rows.
// An inaccessible machine cannot be reported as an empty directory.
pub fn file_source_reply(mode int, current bool, cancelled bool, missing bool, folder bool, count int) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (current && !cancelled && mode >= 1 && mode <= 3)
		(result == 1) == (current && !cancelled && mode == 3 && missing && !folder && count == 0)
		(result == 2) == (current && !cancelled && mode >= 1 && mode <= 3 && !missing
			&& folder && count >= 0 && count <= 20)
{
	if !current || cancelled || mode < 1 || mode > 3 || count < 0 || count > 20 { return 0 }
	if missing { return if mode == 3 && !folder && count == 0 { 1 } else { 0 } }
	return if folder { 2 } else { 0 }
}

// Only a local folder name that fits the active mention can continue it.
pub fn file_source_continue(mode int, directory bool, ends_match bool) bool
	ensures
		result == ((mode == 1 || mode == 3) && directory && !ends_match)
		!result || mode != 2
{
	return (mode == 1 || mode == 3) && directory && !ends_match
}

// Index count is the folder itself. Rank it first when the user just
// entered the folder and last when a name is being completed.
pub fn file_source_score(count int, index int, empty_prefix bool) int
	ensures
		result >= -1 && result <= 21
		(result < 0) == (count < 0 || count > 20 || index < 0 || index > count)
		result < 0 || index == count || (result > 0 && result == count - index)
		result < 0 || index != count || !empty_prefix || result == count + 1
		result < 0 || index != count || empty_prefix || result == 0
{
	if count < 0 || count > 20 || index < 0 || index > count { return -1 }
	if index < count { return count - index }
	return if empty_prefix { count + 1 } else { 0 }
}

// File mentions require machine Use even if a file can be opened with
// Read. Recheck every lookup including the source and target of a link.
pub fn file_source_access(held bool, use_machine bool, same bool, generation i64, fresh i64) bool
	ensures
		result == (held && use_machine && same && generation > 0 && fresh == generation)
{
	return held && use_machine && same && generation > 0 && fresh == generation
}
