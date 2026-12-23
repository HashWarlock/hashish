module roomcheckout

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, render, sha, str_field }
import hashish.internal.roomfs
import hashish.internal.schema { catalog_blank, schema_integer }
import hashish.internal.storage { local, write_new }
import json2
import os
import rand

const conflict = 'Existing Vroom checkout differs from the requested snapshot'
const unsafe_path = 'Expected a private, unlinked Vroom checkout path'

fn positive(value json2.Any) !int {
	n, outside := schema_integer(value)
	if outside != 0 || n < 1 || n > 2147483647 { return error('Invalid Vroom snapshot number') }
	return int(n)
}

// Validate every entry before creating even the staging directory. The
// only serialized metadata is the exact six-field filesystem manifest.
fn validate(manifest map[string]json2.Any, contents map[string]string) !(string, string) {
	product := str_field(manifest, 'product')
	id := str_field(manifest, 'id')
	revision := positive(field(manifest, 'revision'))!
	directories := field(manifest, 'directories')
	files := field(manifest, 'files')
	if manifest.len != 6 || !roomfs.valid_product(product) || !roomfs.valid_room(id)
		|| field(manifest, 'archived') !is bool || directories !is []json2.Any
		|| files !is []json2.Any || files.as_array().len != contents.len || contents.len > 64 {
		return error('Invalid Vroom checkout manifest')
	}
	if directories.as_array().len != roomfs.stages.len {
		return error('Invalid Vroom lifecycle directories')
	}
	for i, stage in directories.as_array() {
		if stage !is string || stage.str() != roomfs.stages[i] {
			return error('Invalid Vroom lifecycle directories')
		}
	}
	mut seen := map[string]bool{}
	for item in files.as_array() {
		if item !is map[string]json2.Any { return error('Invalid Vroom file record') }
		record := item.as_map()
		path := str_field(record, 'path')
		if record.len != 4 || !roomfs.valid_path(path) || path in seen {
			return error('Invalid or repeated Vroom file path')
		}
		seen[path] = true
		version := positive(field(record, 'revision'))!
		size := positive(field(record, 'bytes'))!
		text := contents[path] or { return error('Missing Vroom checkout content') }
		if !contracts.durable_file_version(version, revision, size) || text.len != size
			|| !utf8.validate_str(text) || catalog_blank(text)
			|| text.bytes().any(it == 127 || (it < 32 && it !in [9, 10, 13]))
			|| str_field(record, 'digest') != sha(text) {
			return error('Invalid Vroom checkout content or digest')
		}
		if path.ends_with('.json') {
			parse_json(text) or { return error('Invalid Vroom JSON file') }
		}
	}
	// A Windows device name cannot be a directory. The escape prefix is
	// outside the product slug alphabet, so this mapping is injective.
	slug := if roomfs.portable_product(product) { product } else { '_' + product }
	return '.hashstack/vrooms/' + slug + '/' + id, 'r' + revision.str()
}

fn present(path string) !bool {
	os.lstat(path) or {
		if os.is_not_exist(err) { return false }
		return err
	}
	return true
}

fn check_directory(path string, private bool) ! {
	st := os.lstat(path)!
	if os.is_link(path) || st.get_filetype() != .directory { return error(unsafe_path) }
	$if !windows {
		if st.uid != u32(os.geteuid()) || st.mode & 0o022 != 0 || (private && st.mode & 0o077 != 0) {
			return error(unsafe_path)
		}
	}
}

fn directory(root string, relative string) ! {
	path := local(root, relative)!
	if !present(path)! {
		os.mkdir(path, mode: 0o700) or {
			// A concurrent materialization may have made this parent.
			if !os.is_exist(err) { return err }
		}
	}
	check_directory(path, relative != '.hashstack')!
}

fn checked_text(path string, limit int, private bool) !string {
	st := os.lstat(path)!
	if os.is_link(path) || st.get_filetype() != .regular || st.nlink != 1 {
		return error(unsafe_path)
	}
	if st.size > u64(limit) { return error(conflict) }
	$if !windows {
		if st.uid != u32(os.geteuid()) || st.mode & 0o022 != 0 || (private && st.mode & 0o177 != 0) {
			return error(unsafe_path)
		}
	}
	return os.read_file(path)!
}

fn ensure_ignored(root string) ! {
	path := local(root, '.hashstack/.gitignore')!
	if !present(path)! {
		write_file(root, '.hashstack/.gitignore', '*\n') or {
			if !present(path)! { return err }
		}
	}
	// Do not replace or append to a user's ignore rules. Verify the last
	// active pattern covers the entire private tree, including staging.
	mut last := ''
	for line in checked_text(path, 4096, false)!.split_into_lines() {
		if line != '' && !line.starts_with('#') { last = line }
	}
	if last != '*' { return error('Expected .hashstack/.gitignore to end with *') }
}

fn write_file(root string, relative string, text string) ! {
	path := local(root, relative)!
	// Exclusive create inside a private directory. Never open an existing
	// file for writing, even when retrying a checkout.
	write_new(path, text)!
	$if !windows {
		os.chmod(path, 0o600)!
	}
}

fn verify_tree(root string, relative string, metadata string, contents map[string]string) ! {
	path := local(root, relative)!
	check_directory(path, true)!
	names := os.ls(path)!
	if names.len != roomfs.stages.len + 1 || 'vroom.json' !in names { return error(conflict) }
	meta := local(root, relative + '/vroom.json')!
	if checked_text(meta, metadata.len, true)! != metadata { return error(conflict) }
	mut count := 0
	for stage in roomfs.stages {
		if stage !in names { return error(conflict) }
		dir := local(root, relative + '/' + stage)!
		check_directory(dir, true)!
		for name in os.ls(dir)! {
			key := stage + '/' + name
			expected := contents[key] or { return error(conflict) }
			file := local(root, relative + '/' + key)!
			if checked_text(file, expected.len, true)! != expected { return error(conflict) }
			count++
		}
	}
	if count != contents.len { return error(conflict) }
}

// The caller authorizes a single committed room snapshot. Publish it by
// renaming a complete sibling directory, never by incrementally populating
// a visible revision. A retry must verify all bytes and all names.
pub fn materialize(root string, manifest map[string]json2.Any, contents map[string]string) !string {
	parent, version := validate(manifest, contents)!
	relative := parent + '/' + version
	metadata := render(json2.Any(manifest), .canonical) + '\n'
	if root == '' || root.contains('\x00') { return error(unsafe_path) }
	check_directory(root, false)!
	directory(root, '.hashstack')!
	ensure_ignored(root)!
	for dir in ['.hashstack/vrooms', parent.all_before_last('/'), parent] {
		directory(root, dir)!
	}
	target := local(root, relative)!
	if present(target)! {
		verify_tree(root, relative, metadata, contents)!
		return relative
	}
	staging := parent + '/.stage-' + rand.uuid_v4()
	temp := local(root, staging)!
	os.mkdir(temp, mode: 0o700)!
	mut published := false
	defer {
		if !published { os.rmdir_all(temp) or {} }
	}
	check_directory(temp, true)!
	for stage in roomfs.stages {
		os.mkdir(local(root, staging + '/' + stage)!, mode: 0o700)!
	}
	for path, text in contents {
		write_file(root, staging + '/' + path, text)!
	}
	write_file(root, staging + '/vroom.json', metadata)!
	verify_tree(root, staging, metadata, contents)!
	if !present(target)! {
		os.rename_dir(temp, target) or {
			// If another writer won, only an exact match counts as success.
			if !present(target)! { return err }
			verify_tree(root, relative, metadata, contents)!
			return relative
		}
		published = true
	} else {
		verify_tree(root, relative, metadata, contents)!
	}
	return relative
}
