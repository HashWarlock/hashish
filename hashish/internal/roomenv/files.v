module roomenv

import os
import hashish.internal.contracts
import rand
import hashish.internal.nativefs

// Operations are serialized by the trusted owner of the selected workspace.
// Keep errors independent of local mount names and contents.
fn replace(source string, target string) ! {
	$if windows {
		nativefs.replace_file(source, target) or { return error('permission_denied') }
	} $else {
		os.rename(source, target) or { return error('permission_denied') }
	}
}

fn put_private(path string, data string) !(int, i32) {
	$if windows {
		return nativefs.write_new(path, data)!
	} $else {
		return nativefs.write_private(path, data)!
	}
}

pub fn (e Environment) create_dir(path string) ! {
	request := e.selection.request('mkdir', path)
	e.require_access(request)!
	full := rooted(e.directory, path, false, true)!
	os.mkdir_all(full, mode: 0o700) or { return error('permission_denied') }
	e.require_access(request)!
}

pub fn (e Environment) write_file(path string, data []u8) ! {
	if data.len > maximum { return error(invalid) }
	req := e.selection.request('write', path)
	e.require_access(req)!
	full := rooted(e.directory, path, false, true)!
	if full == e.directory || os.is_dir(full) { return error('is_directory') }
	if os.exists(full) && metadata(full)!.kind != 'file' { return error(invalid) }
	parent := os.dir(full)
	os.mkdir_all(parent, mode: 0o700) or { return error('permission_denied') }
	if rooted(e.directory, path, false, true)! != full { return error(invalid) }
	temp := os.join_path(parent, '.vroom-' + rand.uuid_v4())
	n, rc := put_private(temp, data.bytestr()) or { return error('permission_denied') }
	defer { os.rm(temp) or {} }
	if rc != 0 || n != data.len { return error('unknown') }
	e.require_access(req)!
	if rooted(e.directory, path, false, true)! != full { return error(invalid) }
	replace(temp, full)!
	e.require_access(req)!
}

pub fn (e Environment) rename_file(path string, destination string) ! {
	req := Request{ ...e.selection.request('rename', path), target: destination }
	e.require_access(req)!
	src := rooted(e.directory, path, false, false)!
	dst := rooted(e.directory, destination, false, true)!
	if src == e.directory || dst == e.directory { return error(invalid) }
	replace(src, dst)!
	e.require_access(req)!
}

pub fn (e Environment) remove(path string, recursive bool) ! {
	req := e.selection.request(if recursive { 'remove_tree' } else { 'remove' }, path)
	e.require_access(req)!
	full := rooted(e.directory, path, false, false)!
	if full == e.directory { return error(invalid) }
	if os.is_dir(full) {
		if recursive {
			os.rmdir_all(full) or { return error('permission_denied') }
		} else {
			os.rmdir(full) or { return error('permission_denied') }
		}
	} else {
		os.rm(full) or { return error('permission_denied') }
	}
	e.require_access(req)!
}

pub fn (e Environment) append_file(path string, data []u8) ! {
	e.require_access(e.selection.request('append', path))!
	mut bytes := if e.exists(path)! { e.read_binary(path)! } else { []u8{} }
	if !contracts.env_resize(bytes.len, data.len) { return error(invalid) }
	bytes << data
	e.write_file(path, bytes)!
}

pub fn (e Environment) truncate_file(path string, size i64) ! {
	if !contracts.env_resize(size, 0) { return error(invalid) }
	e.require_access(e.selection.request('truncate', path))!
	mut bytes := e.read_binary(path)!
	if size > bytes.len {
		bytes << []u8{len: int(size) - bytes.len}
	} else {
		bytes.trim(int(size))
	}
	e.write_file(path, bytes)!
}

pub fn (e Environment) flush(path string, directory bool) ! {
	req := e.selection.request('flush', path)
	e.require_access(req)!
	full := rooted(e.directory, path, false, false)!
	if directory && !os.is_dir(full) { return error('not_directory') }
	if !directory && os.is_dir(full) { return error('is_directory') }
	nativefs.flush_environment(full, directory)!
	e.require_access(req)!
}

pub fn (e Environment) canonical(path string) !string {
	req := e.selection.request('resolve', path)
	e.require_access(req)!
	full := rooted(e.directory, path, true, false)!
	e.require_access(req)!
	return full
}

pub fn (e Environment) file_info(path string) !Info {
	req := e.selection.request('info', path)
	e.require_access(req)!
	full := rooted(e.directory, path, true, false)!
	item := metadata(full)!
	e.require_access(req)!
	return item
}

pub fn (e Environment) create_temp_dir(prefix string) !string {
	if prefix.len > 96 || prefix.contains_any('/\\:\x00') { return error(invalid) }
	name := prefix + rand.uuid_v4()
	req := e.selection.request('mkdir', name)
	e.require_access(req)!
	full := rooted(e.directory, name, false, true)!
	os.mkdir(full, mode: 0o700) or { return error('permission_denied') }
	e.require_access(req)!
	return name
}

pub fn (e Environment) create_temp_file(prefix string, suffix string) !string {
	if prefix.len + suffix.len > 160 || (prefix + suffix).contains_any('/\\:\x00') {
		return error(invalid)
	}
	dir := e.create_temp_dir('.vroom-tmp-')!
	path := dir + '/' + prefix + rand.uuid_v4() + suffix
	e.write_file(path, [])!
	return path
}
