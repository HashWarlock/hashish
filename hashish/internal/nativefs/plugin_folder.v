module nativefs

// Keep the native publisher's file set closed. Reuse the same private
// directory handles, durable writes and exclusive rename as recovery.
pub fn publish_plugin_folder(parent string, stage string, leaf string, manifest string,
	server string, guard fn () bool) ! {
	if parent == '' || parent.contains('\x00') || !recovery_child(stage) || !recovery_child(leaf)
		|| stage.to_lower() == leaf.to_lower() || manifest.len !in 1 .. 16385 || server.len !in 1 .. 16385 {
		return error(recovery_failed)
	}
	$if linux || macos || windows {
		check_service_dir(parent)!
		publish_private_directory(parent, stage, leaf, ['plugin.json', 'server.v'], {
			'plugin.json': manifest
			'server.v':    server
		}, guard)!
	} $else {
		return error(recovery_failed)
	}
}
