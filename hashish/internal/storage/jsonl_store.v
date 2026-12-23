module storage

import hashish.internal.model { jsonl_store_name }
import hashish.internal.nativefs

const store_file_limit = 256
const store_byte_limit = 16 * 1024 * 1024
const invalid_store = 'Cannot read a stable local JSONL store'

fn store_sizes(root string, relative string) !map[string]u64 {
	parts := relative.split('/')
	if parts.len !in 1 .. 64 { return error(invalid_store) }
	local(root, relative) or { return error(invalid_store) }
	sizes := nativefs.regular_sizes_under(root, parts, jsonl_store_name, store_file_limit) or {
		return error(invalid_store)
	}
	if 'main.jsonl' !in sizes { return error(invalid_store) }
	mut remaining := u64(store_byte_limit)
	for _, size in sizes {
		if size > remaining { return error('JSONL store exceeds 16 MiB') }
		remaining -= size
	}
	return sizes
}

fn read_store_file(root string, relative string, name string, size u64) !string {
	file := relative + '/' + name
	local(root, file) or { return error(invalid_store) }
	// One extra byte detects growth, including from an empty file.
	data := nativefs.read_under(root, file.split('/'), int(size) + 1) or {
		return error(invalid_store)
	}
	if data.len != size { return error(invalid_store) }
	return data
}

fn check_store_snapshot(root string, relative string, files map[string]string) ! {
	sizes := store_sizes(root, relative)!
	if sizes.len != files.len { return error(invalid_store) }
	for name, size in sizes {
		data := files[name] or { return error(invalid_store) }
		if data.len != size || read_store_file(root, relative, name, size)! != data {
			return error(invalid_store)
		}
	}
	if store_sizes(root, relative)! != sizes { return error(invalid_store) }
}

// This is for a stopped store. Recheck the selected names, sizes and exact
// bytes, without claiming an atomic view of a concurrently written directory.
pub fn read_jsonl_store(root string, relative string) !map[string]string {
	sizes := store_sizes(root, relative)!
	mut files := map[string]string{}
	for name, size in sizes {
		files[name] = read_store_file(root, relative, name, size)!
	}
	check_store_snapshot(root, relative, files)!
	return files
}
