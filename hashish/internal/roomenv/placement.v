module roomenv

import hashish.internal.model
import hashish.internal.nativefs
import os

// Place a typed folder on an approved machine. Normalize dot segments
// within the configured root. The normal selector still rejects symlinks,
// missing folders and platform-specific path aliases in the result.
pub fn project_folder(s Selection, typed string) !string {
	if typed.len !in 1 .. 4097 || typed.contains_u8(0) || !os.is_abs_path(s.root) {
		return error(lost)
	}
	mut path := typed
	if os.is_abs_path(typed) {
		base := os.real_path(s.root)
		if base == '' || !inside(base, typed) { return error(lost) }
		path = typed[base.len..]
	}
	$if windows {
		path = path.replace('\\', '/')
	}
	mut parts := []string{}
	for part in path.split('/') {
		if part in ['', '.'] { continue }
		if part == '..' {
			if parts.len == 0 { return error(lost) }
			parts.pop()
		} else {
			if path_parts(s.root, part)!.len != 1 { return error(lost) }
			parts << part
		}
	}
	if parts.len > 128 { return error(lost) }
	return if parts.len == 0 { '.' } else { parts.join('/') }
}

// Identity survives process restart, but cannot silently follow a renamed
// folder, changed machine generation or a different mount. Never store
// the absolute host path, program definitions or environment variables.
pub fn (e Environment) placement() !string {
	e.require_access(e.selection.request('describe', '.'))!
	return model.sha([e.selection.machine, e.directory, e.identity.device.str(),
		e.identity.inode.str(), e.initial.generation.str()].join('\x00'))
}

pub fn (e Environment) can_read(path string) bool {
	return !e.selection.cancelled() && e.admitted(e.selection.request('read', path))
}

// The coding tool authorizes an exact relative path. Reject links at
// every component and refuse a truncated snapshot. The tool checks UTF-8.
pub fn (e Environment) project_text(path string) !string {
	if os.is_abs_path(path) { return error(invalid) }
	req := e.selection.request('read', path)
	e.require_access(req)!
	rooted(e.directory, path, false, false)!
	parts := path_parts(e.directory, path)!
	snap := nativefs.snapshot_under(e.directory, parts, 2048, none) or { return error(invalid) }
	e.require_access(req)!
	if snap.file.size != snap.data.len { return error(invalid) }
	return snap.data.bytestr()
}
