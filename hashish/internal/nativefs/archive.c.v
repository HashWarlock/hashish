module nativefs

// Reuse the durable, private create-and-publish operation with a fixed
// encrypted payload name. No caller can supply an arbitrary file list.
pub fn publish_archive(root string, staging string, destination string, body string) ! {
	if root == '' || root.contains('\x00') || !recovery_child(staging) || !recovery_child(destination)
		|| staging.to_lower() == destination.to_lower() || body == '' {
		return error(recovery_failed)
	}
	$if linux || macos || windows {
		publish_private_directory(root, staging, destination, ['workspace.vrb'], {'workspace.vrb': body}, none)!
	} $else {
		return error(recovery_failed)
	}
}

// Publish ciphertext and its authenticated manifest together. Construct all
// filenames here. Recheck the grant after flushing, before the exclusive move.
pub fn publish_chunks(root string, staging string, destination string, chunks []string, manifest string, guard fn () bool) ! {
	if root == '' || root.contains('\x00') || !recovery_child(staging) || !recovery_child(destination)
		|| staging.to_lower() == destination.to_lower() || manifest.len !in 28 .. 4125
		|| chunks.len > 256 {
		return error(recovery_failed)
	}
	mut names := []string{}
	mut files := map[string]string{}
	for index, part in chunks {
		if part.len !in 29 .. 1048605 { return error(recovery_failed) }
		name := index.str() + '.vrb'
		names << name
		files[name] = part
	}
	names << 'slot.vrb'
	files['slot.vrb'] = manifest
	$if linux || macos || windows {
		publish_private_directory(root, staging, destination, names, files, guard)!
	} $else {
		return error(recovery_failed)
	}
}
