module nativefs

// Reuse the durable, private create-and-publish operation with a fixed
// encrypted payload name. No caller can supply an arbitrary file list.
pub fn publish_archive(root string, staging string, destination string, body string) ! {
	if root == '' || root.contains('\x00') || !recovery_child(staging) || !recovery_child(destination)
		|| staging.to_lower() == destination.to_lower() || body == '' {
		return error(recovery_failed)
	}
	$if linux || macos || windows {
		publish_private_directory(root, staging, destination, ['workspace.vrb'], {'workspace.vrb': body})!
	} $else {
		return error(recovery_failed)
	}
}
