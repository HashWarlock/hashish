module contracts

fn git_revoked_step(then bool, now bool, same bool) bool
	ensures
		result == (then && now && same)
{
	held := git_access(true, true, then, true)
	fresh := git_access(true, true, now, same)
	return git_patch_allowed(true, true, true, held && fresh)
}

fn git_rename_step(listed bool, old bool, new_name bool) bool
	ensures
		result == (listed && old && new_name)
{
	access := git_access(true, true, true, true)
	return git_patch_allowed(listed, new_name, old, access)
}

fn git_moved_step(entries int, older int, newer int) bool
	ensures
		!result
{
	visible := git_visible(entries, true)
	return git_range(visible, older, newer, false)
}

fn git_window_step(commits int, oldest int) bool
	ensures
		!result || (oldest >= 0 && oldest <= 200)
		!result || commits < 0 || oldest <= commits
{
	count := git_visible(commits, true)
	return git_range(count + 1, oldest, 0, true)
}

fn git_unborn_step(head bool) int
	ensures
		(result == 2) == head
		(result == 1) == !head
{
	return git_before(true, head, false, false, false)
}

fn git_missing_parent_step(root bool) int
	ensures
		(result == 1) == root
		(result == 0) == !root
{
	return git_before(false, true, true, false, root)
}

fn git_timeout_step(bytes int, input int, patch bool) int
	ensures
		result == -1
{
	return git_capture(15000, 0, bytes, input, 1048576, patch)
}

fn git_last_byte_step(patch bool) int
	ensures
		(result == 1) == patch
		(result == -1) == !patch
{
	initial := git_capture(0, 0, 1048575, 1, 1048576, patch)
	if initial != 0 { return -1 }
	return git_capture(1, 0, 1048576, 1, 1048576, patch)
}

fn git_untracked_step(visible bool, regular bool, size i64, index int) bool
	ensures
		!result || (visible && regular && size >= 0 && size <= 1048576)
		!result || (index >= 0 && index < 200)
{
	if !git_patch_allowed(visible, true, true, true) { return false }
	return git_count_untracked(index, size, regular)
}

fn git_fold_step(depth int, base int, count int, changed bool, exists bool, nested bool) bool
	ensures
		result == (base >= 0 && depth > base && depth <= 63 && count >= 100
			&& !changed && !exists && !nested)
{
	candidate := git_group(count, changed, false, false)
	if !candidate || git_folder_level(depth, base) < 0 { return false }
	return git_group(count, false, exists, nested)
}

fn git_child_level_step(base int) int
	ensures
		result == 0
{
	if base < 0 || base >= 63 { return 0 }
	return git_folder_level(base + 1, base)
}

fn git_preview_step(full bool, prefix bool, counted bool, matched bool) bool
	ensures
		result == (full && prefix && counted && matched)
{
	selected := git_revision_source(full, true, prefix)
	return selected && git_count_source(counted, matched)
}

fn git_partial_step(short bool, prefix bool, previous bool) bool
	ensures
		!result
{
	return git_revision_source(false, short, prefix) || git_count_source(false, previous)
}
