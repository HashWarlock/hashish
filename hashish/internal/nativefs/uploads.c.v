module nativefs

import os

const upload_failed = 'Upload unavailable'

// Never follow a session link or overwrite a prior result. The first
// generation is published as a complete directory. Later calls append
// exclusive files to that same private session directory.
pub fn publish_uploads(root string, staging string, session string, names []string, files map[string]string, guard fn () bool) ! {
	if !os.is_abs_path(root) || root.contains('\x00') || !recovery_child(staging)
		|| !recovery_child(session) || staging.to_lower() == session.to_lower()
		|| names.len !in 1 .. 33 || names.len != files.len {
		return error(upload_failed)
	}
	mut seen := map[string]bool{}
	for name in names {
		if !recovery_child(name) || name !in files || name.to_lower() in seen {
			return error(upload_failed)
		}
		seen[name.to_lower()] = true
	}
	$if linux || macos || windows {
		check_service_dir(root)!
		if !guard() { return error(upload_failed) }
		if !os.exists(os.join_path(root, session)) {
			publish_private_directory(root, staging, session, names, files, guard)!
		} else {
			append_uploads(root, session, names, files, guard)!
		}
	} $else {
		return error(upload_failed)
	}
}
