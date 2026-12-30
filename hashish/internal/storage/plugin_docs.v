module storage

import hashish.internal.nativefs

// The larger text allowance belongs only to the documented Markdown
// files. Keep manifest, executable and arbitrary file limits unchanged.
pub const panel_text_bytes = 1048576

pub fn plugin_topic_name(name string) bool {
	return name.len in 1 .. 253 && !name.starts_with('-') && !name.ends_with('-') && !name.contains('--')
		&& name.bytes().all(it.is_digit() || (it >= `a` && it <= `z`) || it == `-`)
}

pub fn plugin_document(root string, folder string, leaf string, metadata bool) !(i64, string) {
	parts := folder.split('/')
	if parts.len !in 1 .. 63 || parts.any(it == '' || it.starts_with('.')) {
		return error('Invalid plugin document')
	}
	if leaf !in ['README.md', 'CHANGELOG.md'] && !(leaf.starts_with('docs/') && leaf.ends_with('.md')
		&& plugin_topic_name(leaf[5..leaf.len - 3])) {
		return error('Invalid plugin document')
	}
	relative := folder + '/' + leaf
	local(root, relative)!
	sequence := relative.split('/')
	identity := nativefs.prefix_under(root, sequence, 0)!.file
	if metadata || identity.size > panel_text_bytes { return identity.size, '' }
	data := nativefs.snapshot_under(root, sequence, panel_text_bytes, identity)!.data
	return identity.size, data.bytestr()
}
