module storage

import hashish.internal.contracts
import hashish.internal.model { parse_json, unique_json_keys }
import hashish.internal.nativefs
import json2
import os
import rand

// Win32 strips trailing spaces and periods and reserves device names even
// when they have an extension. A catalog entry must denote an ordinary path.
pub fn windows_component(part string) bool {
	if part.trim_right(' .') != part || part.contains_any('<>"|?*')
		|| part.bytes().any(it < 32) {
		return false
	}
	base := part.all_before('.').trim_right(' ').to_upper()
	if base in ['CON', 'PRN', 'AUX', 'NUL', 'CONIN$', 'CONOUT$'] {
		return false
	}
	if base.starts_with('COM') || base.starts_with('LPT') {
		return base[3..] !in ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9', '¹', '²', '³']
	}
	return true
}

// Catalog addresses always use forward slashes, even on Windows. Check each
// component before using it, including symlinks with missing targets.
pub fn local(root string, file string) !string {
	mut path := root
	for part in file.split('/') {
		if part in ['', '.', '..'] || part.contains_any('\\:\x00') {
			return error('Unsafe relative path: ' + file)
		}
		$if windows {
			if !windows_component(part) {
				return error('Unsafe Windows path: ' + file)
			}
		}
		path = os.join_path(path, part)
		if os.is_link(path) {
			return error('Symlink not allowed: ' + file)
		}
	}
	return path
}

pub fn docs_path(root string, file string) !string {
	if !file.starts_with('docs/') {
		return error('Local documents must be under docs/: ' + file)
	}
	return local(root, file)!
}

pub fn object_from(text string, source string) !map[string]json2.Any {
	value := parse_json(text) or { return error('Cannot read ${source}: ${err}') }
	if value !is map[string]json2.Any { return error('${source} must be an object') }
	return value.as_map()
}

// Read once so approval and duplicate-key detection see the same bytes.
pub fn read_policy_object(path string) !map[string]json2.Any {
	text := os.read_file(path)!
	registry := object_from(text, path)!
	if !unique_json_keys(text, registry) { return error('Duplicate policy field') }
	return registry
}

pub fn read_object(path string) !map[string]json2.Any {
	return object_from(os.read_file(path)!, path)!
}

pub fn write_new(path string, body string) ! {
	written, closed := nativefs.write_new(path, body) or {
		return error('Cannot create ${path}: ${err}')
	}
	if !contracts.write_complete(body.len, written, closed) {
		os.rm(path) or {}
		return error('Could not finish writing ${path}')
	}
}

// Replace the entire file without an unlink or copy window. All callers
// stage the replacement in the destination directory.
pub fn replace_file(temp string, path string) ! {
	if os.is_dir(path) {
		return error('Cannot replace a directory: ' + path)
	}
	$if windows {
		nativefs.replace_file(temp, path)!
	} $else {
		os.rename(temp, path)!
	}
}

pub fn replace_text(path string, body string) ! {
	temp := path + '.' + rand.uuid_v4()
	write_new(temp, body)!
	replace_file(temp, path) or {
		os.rm(temp) or {}
		return err
	}
}

// Undo only files written by this operation. User edits to scaffold files
// must survive both successful upgrades and failures after a partial write.
pub struct FileChanges {
mut:
	created  []string
	replaced map[string]string
}

pub fn (mut changes FileChanges) create(root string, files map[string]string) ! {
	for file, _ in files {
		path := local(root, file)!
		if os.exists(path) { return error('Refusing to overwrite ' + path) }
	}
	for file, content in files {
		path := local(root, file)!
		os.mkdir_all(os.dir(path))!
		write_new(path, content)!
		changes.created << path
	}
}

pub fn (mut changes FileChanges) refresh(path string, before string, after string) ! {
	if before != after && os.exists(path) && os.read_file(path)! == before {
		replace_text(path, after)!
		changes.replaced[path] = before
	}
}

pub fn (changes FileChanges) rollback() {
	for path, text in changes.replaced {
		replace_text(path, text) or { eprintln('Could not restore ${path}: ${err}') }
	}
	for path in changes.created {
		os.rm(path) or { eprintln('Could not roll back ${path}: ${err}') }
	}
}
