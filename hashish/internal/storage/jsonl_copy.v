module storage

import hashish.internal.model { jsonl_store_name }
import hashish.internal.nativefs
import os
import rand

const copy_error = 'Cannot publish Durable store. Use a new directory name under the selected root.'

// The destination is one fresh child of the operator-selected directory.
// The adapter pins the parent and enforces no replacement at publication.
// It cannot be used to write a path from an untrusted record.
pub fn publish_jsonl_store(root string, destination string, files map[string]string) ! {
	if destination.len !in 1 .. 129 || !destination[0].is_alnum()
		|| !destination.bytes().all(it.is_alnum() || it in [45, 46, 95]) || !windows_component(destination) {
		return error(copy_error)
	}
	path := local(root, destination) or { return error(copy_error) }
	if os.exists(path) || 'main.jsonl' !in files || files.len > store_file_limit {
		return error(copy_error)
	}
	mut names := []string{cap: files.len}
	mut remaining := store_byte_limit
	for name, bytes in files {
		if !jsonl_store_name(name) || name.ends_with('.reclaim') || bytes.len > remaining {
			return error(copy_error)
		}
		remaining -= bytes.len
		if name != 'main.jsonl' { names << name }
	}
	names.sort()
	names << 'main.jsonl'
	staging := '.vroom-recovery-' + rand.uuid_v4()
	nativefs.publish_recovery(root, staging, destination, names, files) or {
		if err.msg() == 'Published directory sync failed' {
			return error('Recovery copy published. Directory sync failed. Verify the copy before use.')
		}
		return error(copy_error)
	}
}

// Catch a changed input during planning. A stopped source remains necessary
// because a writer could resume between this check and publication.
pub fn publish_jsonl_commit(root string, source string, destination string, original map[string]string,
	updated map[string]string) ! {
	check_store_snapshot(root, source, original)!
	publish_jsonl_store(root, destination, updated)!
}
