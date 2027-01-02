module roomenv

import crypto.sha256
import encoding.utf16
import encoding.utf8
import hashish.internal.nativefs

struct StampName {
	name  string
	units []u16
}

fn stamp_order(a &StampName, b &StampName) int {
	for i in 0 .. int_min(a.units.len, b.units.len) {
		if a.units[i] != b.units[i] { return int(a.units[i]) - int(b.units[i]) }
	}
	return a.units.len - b.units.len
}

struct StampFolder {
mut:
	items []StampName
	valid bool = true
}

// Record just the immediate names. Declining each entry in the filter
// avoids all child metadata probes, including for links and special files.
fn stamp_folder(root string, parts []string) !SettingsStamp {
	mut names := &StampFolder{}
	nativefs.named_entries_under(root, parts, fn [mut names] (name string) bool {
		if !utf8.validate_str(name) {
			names.valid = false
			return false
		}
		names.items << StampName{name, utf16.encode(name)}
		return false
	}, 4096, fn [names] () bool {
		return names.valid && names.items.len <= 4096
	}) or { return error(invalid_setting) }
	if !names.valid || names.items.len > 4096 { return error(invalid_setting) }
	names.items.sort_with_compare(stamp_order)
	return SettingsStamp{kind: 'folder', entries: names.items.map(it.name)}
}

// Capture an explicitly authorized watch path below the selected root.
// A watch grant alone permits neither a directory listing nor a file
// digest. Resolve and authorize link targets separately in the host.
pub fn (e Environment) settings_stamp(path string) !SettingsStamp {
	watch := e.selection.request('watch', path)
	e.require_access(watch)!
	parts := path_parts(e.directory, path)!
	where := nativefs.locate_under(e.directory, parts) or {
		e.require_access(watch)!
		return SettingsStamp{}
	}
	if where.kind == 'missing' {
		e.require_access(watch)!
		return SettingsStamp{}
	}
	if where.kind !in ['folder', 'file'] { return error(invalid_setting) }
	req := e.selection.request(if where.kind == 'file' { 'read' } else { 'list' }, path)
	e.require_access(req)!
	e.require_access(watch)!
	mut stamp := SettingsStamp{}
	if where.kind == 'folder' {
		stamp = stamp_folder(e.directory, parts)!
	} else {
		if where.size > maximum { return error(invalid_setting) }
		data := nativefs.snapshot_under(e.directory, parts, maximum, none) or {
			e.require_access(req)!
			e.require_access(watch)!
			return SettingsStamp{}
		}
		mut hash := sha256.new()
		for i := 0; i < data.data.len; i += 65536 {
			e.require_access(req)!
			hash.write(data.data[i..int_min(i + 65536, data.data.len)]) or { return error(invalid_setting) }
		}
		stamp = SettingsStamp{kind: 'file', size: data.file.size, mtime: data.mtime_ms, hash: hash.sum([]).hex()}
	}
	e.require_access(req)!
	e.require_access(watch)!
	return stamp
}
