module nativefs

const recovery_failed = 'Cannot publish recovery copy'

fn recovery_child(name string) bool {
	return name !in ['', '.', '..'] && !name.contains_any('/\\:\x00') && name.trim_right(' .') == name
}

// The caller validates the platform's component rules and store filenames.
// Refuse partial plans or path separators even at this native boundary.
pub fn publish_recovery(root string, staging string, destination string, names []string, files map[string]string) ! {
	if root == '' || root.contains('\x00') || !recovery_child(staging) || !recovery_child(destination)
		|| staging.to_lower() == destination.to_lower() || names.len == 0 || names.len != files.len
		|| names.last() != 'main.jsonl' {
		return error(recovery_failed)
	}
	mut seen := map[string]bool{}
	for name in names {
		if !recovery_child(name) || name !in files || name in seen { return error(recovery_failed) }
		seen[name] = true
	}
	$if linux || macos || windows {
		publish_private_directory(root, staging, destination, names, files)!
	} $else {
		return error(recovery_failed)
	}
}
