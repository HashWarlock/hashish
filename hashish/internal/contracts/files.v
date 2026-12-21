module contracts

// Opening a new file can fail before the caller owns the path. Apply this
// check only after a successful exclusive create, before publishing the file.
pub fn write_complete(expected int, written int, close_status i32) bool
	requires
		expected >= 0
	ensures
		!result || (written >= 0 && written == expected && close_status == 0)
		written != expected || close_status != 0 || result
{
	return written == expected && close_status == 0
}

// The encrypted representation on Windows can be larger than the login data.
pub fn session_size_allowed(size u64, on_disk bool) bool
	ensures
		!result || (size > 0 && size <= 131072)
		!result || on_disk || size <= 65536
		size == 0 || size > 65536 || result
		!on_disk || size == 0 || size > 131072 || result
{
	if size == 0 {
		return false
	}
	return size <= 65536 || (on_disk && size <= 131072)
}

// The caller supplies OS observations. A missing entry is distinct from a
// failed metadata lookup, and Windows lstat can follow a reparse point.
pub struct CacheEntry {
pub:
	missing   bool
	reparse   bool
	directory bool
	regular   bool
	links     u64
	windows   bool
	owner     bool
	mode      u32
}

// Only the home may be readable by other accounts. On Windows the user's
// profile ACL and DPAPI replace POSIX permission checks.
pub fn cache_entry_allowed(entry CacheEntry, directory bool, home bool) bool
	ensures
		!entry.missing || (result == (!home && !entry.reparse))
		entry.missing || (result == (!entry.reparse && (directory || !home)
			&& directory == entry.directory && directory != entry.regular
			&& (directory || entry.links == 1)
			&& (entry.windows || (entry.owner && entry.mode & 0o022 == 0
				&& (home || entry.mode & 0o077 == 0)))))
{
	if entry.reparse || (home && !directory) {
		return false
	}
	if entry.missing {
		return !home
	}
	if directory {
		if !entry.directory || entry.regular {
			return false
		}
	} else if entry.directory || !entry.regular || entry.links != 1 {
		return false
	}
	if entry.windows {
		return true
	}
	mask := if home { u32(0o022) } else { u32(0o077) }
	return entry.owner && entry.mode & mask == 0
}
