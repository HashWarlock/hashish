module hashish

import json2
import os
import rand

// Win32 strips trailing spaces and periods and reserves device names even
// when they have an extension. A catalog entry must denote an ordinary path.
fn windows_component(part string) bool {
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
fn local(root string, file string) !string {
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

fn docs_path(root string, file string) !string {
	if !file.starts_with('docs/') {
		return error('Local documents must be under docs/: ' + file)
	}
	return local(root, file)!
}

fn object_from(text string, source string) !map[string]json2.Any {
	value := parse_json(text) or { return error('Cannot read ${source}: ${err}') }
	if value !is map[string]json2.Any { return error('${source} must be an object') }
	return value.as_map()
}

fn read_object(path string) !map[string]json2.Any {
	return object_from(os.read_file(path)!, path)!
}

// V's open_file ignores the exclusive flag. Use the C11 'x' mode so a
// competing initializer cannot cause an existing source file to be truncated.
fn write_new(path string, body string) ! {
	fp := os.vfopen(path, 'wbx') or { return error('Cannot create ${path}: ${err}') }
	written := C.fwrite(body.str, 1, u32(body.len), fp)
	closed := C.fclose(fp)
	if int(written) != body.len || closed != 0 {
		os.rm(path) or {}
		return error('Could not finish writing ${path}')
	}
}

// Replace the entire file without an unlink or copy window. All callers
// stage the replacement in the destination directory.
fn replace_file(temp string, path string) ! {
	if os.is_dir(path) {
		return error('Cannot replace a directory: ' + path)
	}
	$if windows {
		windows_replace_file(temp, path)!
	} $else {
		os.rename(temp, path)!
	}
}

fn replace_text(path string, body string) ! {
	temp := path + '.' + rand.uuid_v4()
	write_new(temp, body)!
	replace_file(temp, path) or {
		os.rm(temp) or {}
		return err
	}
}

// Undo only files written by this operation. User edits to scaffold files
// must survive both successful upgrades and failures after a partial write.
struct FileChanges {
mut:
	created  []string
	replaced map[string]string
}

fn (mut changes FileChanges) create(root string, files map[string]string) ! {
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

fn (mut changes FileChanges) refresh(path string, before string, after string) ! {
	if before != after && os.exists(path) && os.read_file(path)! == before {
		replace_text(path, after)!
		changes.replaced[path] = before
	}
}

fn (changes FileChanges) rollback() {
	for path, text in changes.replaced {
		replace_text(path, text) or { eprintln('Could not restore ${path}: ${err}') }
	}
	for path in changes.created {
		os.rm(path) or { eprintln('Could not roll back ${path}: ${err}') }
	}
}
