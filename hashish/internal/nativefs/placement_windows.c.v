module nativefs

import os

// Reject reparse points including junctions. Hold all ancestor handles
// without delete sharing until the final open or exclusive creation.
fn place_local(root string, names []string, create bool, data ?string, guard fn () bool) !Located {
	mut path := os.abs_path(root)
	mut parents := []voidptr{cap: names.len + 1}
	defer {
		for h in parents { C.CloseHandle(h) }
	}
	parents << publication_directory(path)!
	for i, name in names {
		if i + 1 == names.len {
			if contents := data {
				if !guard() { return error(upload_failed) }
				write_recovery_stage(path, [name], {
					name: contents
				})!
				return Located{ kind: 'created', count: names.len }
			}
		}
		path = os.join_path(path, name)
		folder := publication_directory(path) or {
			if err.code() in [2, 3] {
				if !create { return Located{ kind: 'missing', count: i } }
				if !guard() { return error('Cannot create local folder') }
				os.mkdir(path) or {
					if !os.is_dir(path) { return error('Cannot create local folder') }
				}
				parents << publication_directory(path)!
				continue
			}
			if i + 1 == names.len && !create && data == none {
				snap := prefix_under(root, names, 0)!
				return Located{ kind: 'file', count: names.len, size: snap.file.size }
			}
			return error('Invalid local path')
		}
		parents << folder
	}
	return Located{ kind: 'folder', count: names.len }
}
