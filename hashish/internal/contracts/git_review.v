module contracts

// A history grant is additional to ordinary workspace read access. A
// repository is one authorization unit, including names before a rename.
pub fn git_access(workspace bool, read bool, review bool, current bool) bool
	ensures
		result == (workspace && read && review && current)
		review || !result
		current || !result
{
	return workspace && read && review && current
}

// A visible timeline is newest first, with at most 200 commits and one
// optional working entry. Never submit a caller-supplied revspec to Git.
pub fn git_range(entries int, oldest int, newest int, reviewed bool) bool
	ensures
		result == (reviewed && entries >= 1 && entries <= 201 && newest >= 0
			&& oldest >= newest && oldest < entries)
		!result || (oldest >= 0 && newest < entries)
		reviewed || !result
{
	if !reviewed || entries < 1 || entries > 201 { return false }
	return newest >= 0 && oldest >= newest && oldest < entries
}

// 0 refuse, 1 empty tree, 2 current HEAD, 3 actual first parent.
// A failed read is never evidence that a commit was the root.
pub fn git_before(working bool, head bool, verified bool, parent bool, root bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == ((working && !head) || (!working && verified && root && !parent))
		(result == 2) == (working && head)
		(result == 3) == (!working && verified && parent && !root)
		result != 0 || !working
{
	if working {
		if head { return 2 }
		return 1
	}
	if !verified || parent == root { return 0 }
	if root { return 1 }
	return 3
}

// Bound each read-only process and all output, including diagnostic bytes.
// -1 abort, 0 consume the entire chunk, 1 end a patch at its byte limit.
pub fn git_capture(elapsed i64, diagnostics int, used int, incoming int, capacity int,
	patch bool) int
	ensures
		result >= -1 && result <= 1
		result < 0 || (elapsed >= 0 && elapsed < 15000 && diagnostics >= 0 && diagnostics <= 65536)
		result < 0 || (used >= 0 && used <= capacity && capacity <= 8388608)
		result < 0 || (incoming >= 0 && incoming <= 4096)
		result != 0 || incoming <= capacity - used
		result != 1 || (patch && incoming > capacity - used)
		elapsed < 0 || elapsed >= 15000 || diagnostics < 0 || diagnostics > 65536
			|| used < 0 || used > capacity || capacity <= 0 || capacity > 8388608
			|| incoming < 0 || incoming > 4096 || result == 0 || incoming > capacity - used
		!patch || elapsed < 0 || elapsed >= 15000 || diagnostics < 0 || diagnostics > 65536
			|| used < 0 || used > capacity || capacity <= 0 || capacity > 8388608
			|| incoming < 0 || incoming > 4096 || result >= 0
{
	if elapsed < 0 || elapsed >= 15000 || diagnostics < 0 || diagnostics > 65536 { return -1 }
	if used < 0 || used > capacity || capacity <= 0 || capacity > 8388608
		|| incoming < 0 || incoming > 4096 { return -1 }
	if incoming <= capacity - used { return 0 }
	if patch { return 1 }
	return -1
}

pub fn git_patch_exit(untracked bool, code int) bool
	ensures
		result == (code == 0 || (untracked && code == 1))
		untracked || !result || code == 0
{
	return code == 0 || (untracked && code == 1)
}

// A patch must come from the range's own change list, with both paths
// eligible. A reader cannot name an arbitrary file to the patch runner.
pub fn git_patch_allowed(listed bool, current bool, previous bool, authorized bool) bool
	ensures
		result == (listed && current && previous && authorized)
		!result || (listed && authorized)
{
	return listed && current && previous && authorized
}

pub fn git_group(added int, touched bool, existed bool, hidden bool) bool
	ensures
		result == (added >= 100 && !touched && !existed && !hidden)
		!result || added > 0
{
	if touched || existed || hidden { return false }
	return added >= 100
}

pub fn git_count_untracked(index int, bytes i64, regular bool) bool
	ensures
		result == (index >= 0 && index < 200 && regular && bytes >= 0 && bytes <= 1048576)
		index < 200 || !result
{
	if !regular || index < 0 || index >= 200 { return false }
	return bytes >= 0 && bytes <= 1048576
}

pub fn git_visible(count int, timeline bool) int
	ensures
		result >= 0 && result <= 3000
		!timeline || result <= 200
		count > 0 || result == 0
		count < 0 || result <= count
		count < 0 || count > 200 || result == count
		timeline || count < 0 || count > 3000 || result == count
		!timeline || count <= 200 || result == 200
		timeline || count <= 3000 || result == 3000
{
	if count <= 0 { return 0 }
	if timeline && count > 200 { return 200 }
	if count > 3000 { return 3000 }
	return count
}

// A folder occupies at most 63 of the 64 permitted path components.
// Its first child is level zero in a review scoped to that folder.
pub fn git_folder_level(depth int, base int) int
	ensures
		result >= -1 && result < 63
		(result >= 0) == (base >= 0 && depth > base && depth <= 63)
		result < 0 || result + base + 1 == depth
{
	if base < 0 || depth <= base || depth > 63 { return -1 }
	return depth - base - 1
}

// Display records can contain placeholder identifiers. An executable
// selection always needs a full commit ID and its own short prefix.
pub fn git_revision_source(full bool, short bool, prefix bool) bool
	ensures
		result == (full && short && prefix)
		!result || full
		!result || prefix
{
	return full && short && prefix
}

// A missing row in a preview has no counts. In a live diff every row
// must be matched on both names before any change may be returned.
pub fn git_count_source(found bool, same_previous bool) bool
	ensures
		result == (found && same_previous)
		!result || found
		!result || same_previous
{
	return found && same_previous
}
