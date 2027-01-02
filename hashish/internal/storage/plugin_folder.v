module storage

import hashish.internal.nativefs
import rand

// Publish only below an existing private directory approved by the
// embedding host. A competing writer cannot replace an existing target.
pub fn create_plugin_folder(parent string, leaf string, manifest string, server string,
	guard fn () bool) ! {
	local(parent, leaf)!
	if !guard() { return error('Plugin creation unavailable') }
	nativefs.publish_plugin_folder(parent, '.plugin-' + rand.uuid_v4(), leaf, manifest, server, guard)!
}

pub fn create_plugin_kit(parent string, leaf string, files map[string]string, guard fn () bool) ! {
	local(parent, leaf)!
	if !guard() { return error('Plugin creation unavailable') }
	nativefs.publish_plugin_kit(parent, '.plugin-' + rand.uuid_v4(), leaf, files, guard)!
}
