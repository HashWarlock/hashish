module nativefs

pub struct LocalEntry {
pub:
	folder bool
	size   u64
}

// Existing callers require a closed set of regular files. Directory
// browsing additionally returns folders and excludes special entries.
pub fn regular_sizes_under(root string, parts []string, include fn (string) bool, limit int) !map[string]u64 {
	rows := list_under(root, parts, include, limit, false)!
	mut sizes := map[string]u64{}
	for name, row in rows {
		sizes[name] = row.size
	}
	return sizes
}

pub fn directory_under(root string, parts []string, include fn (string) bool, limit int) !map[string]LocalEntry {
	return list_under(root, parts, include, limit, true)!
}
