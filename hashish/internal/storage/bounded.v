module storage

import hashish.internal.contracts
import hashish.internal.nativefs

// A successful read at the limit includes one extra byte if present.
// Callers can distinguish a valid exact fit from a truncated prefix.
pub fn read_local_bounded(root string, relative string, limit int) !string {
	parts := relative.split('/')
	if !contracts.plugin_read_limit(limit, parts.len) {
		return error('Invalid local file bounds')
	}
	local(root, relative) or { return error('Unsafe local file path') }
	return nativefs.read_under(root, parts, limit + 1)!
}
