module nativefs

pub struct LocalEntry {
pub:
	folder bool
	size   u64
	link   bool
}

// Existing callers require a closed set of regular files. Directory
// browsing additionally returns folders and excludes special entries.
pub fn regular_sizes_under(root string, parts []string, include fn (string) bool, limit int) !map[string]u64 {
	rows := list_under(root, parts, include, limit, false, false, all_entries, none)!
	mut sizes := map[string]u64{}
	for name, row in rows {
		sizes[name] = row.size
	}
	return sizes
}

pub fn directory_under(root string, parts []string, include fn (string) bool, limit int) !map[string]LocalEntry {
	return list_under(root, parts, include, limit, true, false, all_entries, none)!
}

fn all_entries() bool {
	return true
}

// Stop after the first entry past the caller's budget. Invoke more before
// the name and metadata filters, so skipped entries also consume budget.
pub fn scan_under(root string, parts []string, include fn (string) bool, limit int,
	more fn () bool, record fn (string, bool)) ! {
	list_under(root, parts, include, limit, true, false, more, record)!
}

// Report one completed entry for every admitted budget slot. Empty
// stands for a filtered name. No name or metadata crosses that filter.
fn scanned(name string, items map[string]LocalEntry, record fn (string, bool)) {
	item := items[name] or {
		record('', false)
		return
	}
	record(name, item.folder)
}

// Only expose link *names* to the scoped Files host. Never stat a target.
// Existing directory, lookup and regular-file callers still omit links.
pub fn named_entries_under(root string, parts []string, include fn (string) bool, limit int,
	more fn () bool) !map[string]LocalEntry {
	return list_under(root, parts, include, limit, true, true, more, none)!
}
