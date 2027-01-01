module nativefs

// Probe one mount without following links. A link is a request to the
// caller to check a new logical address. Its target is never opened here.
pub struct Located {
pub:
	kind  string
	count int
	link  string
	size  i64
}

fn placement_names(parts []string) ! {
	if parts.len > 64 || !parts.all(recovery_child(it)) { return error('Invalid local path') }
}

pub fn locate_under(root string, parts []string) !Located {
	placement_names(parts)!
	return place_local(root, parts, false, all_entries)!
}

pub fn create_folders_under(root string, parts []string, guard fn () bool) ! {
	placement_names(parts)!
	got := place_local(root, parts, true, guard)!
	if got.kind != 'folder' || got.count != parts.len { return error('Invalid local folder') }
}
