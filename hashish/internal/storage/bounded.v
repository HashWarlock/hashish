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

// Offline inspection only. Leave the separate 64 KiB plugin limit intact.
// Traverse the same protected handles, and detect a file even one byte over.
pub fn read_transcript(root string, relative string) !string {
	parts := relative.split('/')
	if !relative.ends_with('.jsonl') || parts.len !in 1 .. 65 {
		return error('Expected a local .jsonl file')
	}
	local(root, relative) or { return error('Unsafe transcript path') }
	bytes := nativefs.read_under(root, parts, contracts.portable_max_bytes + 1)!
	if bytes.len > contracts.portable_max_bytes { return error('Transcript exceeds 4 MiB') }
	return bytes
}

// npm writes one lock per workspace, frequently larger than the 64 KiB
// per-plugin bound. Only this filename has a separate 4 MiB allowance.
pub fn read_package_lock(root string, relative string) !string {
	parts := relative.split('/')
	if parts.len !in 2 .. 65 || parts.last() != 'package-lock.json' {
		return error('Invalid package lockfile')
	}
	local(root, relative) or { return error('Unsafe package lockfile path') }
	return nativefs.snapshot_under(root, parts, contracts.portable_max_bytes, none)!.data.bytestr()
}
