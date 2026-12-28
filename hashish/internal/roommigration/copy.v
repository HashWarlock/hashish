module roommigration

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import hashish.internal.storage
import os
import rand

const max_file = 256 * 1024 * 1024
const sidecars = ['-wal', '-journal', '-shm']

fn component(name string) bool {
	return name !in ['', '.', '..'] && !name.contains_any('/\\:\x00') && storage.windows_component(name)
}

fn present(path string) bool {
	return os.is_link(path) || os.exists(path)
}

fn regular(path string) ! {
	if os.is_link(path) { return error(invalid) }
	st := os.lstat(path)!
	if st.get_filetype() != .regular || st.nlink > 1 { return error(invalid) }
}

fn folder(path string) ! {
	if os.is_link(path) || !os.is_dir(path) { return error(invalid) }
}

fn private_copy(path string, body string) ! {
	create := $if windows { nativefs.write_new } $else { nativefs.write_private }
	written, closed := create(path, body)!
	if !contracts.write_complete(body.len, written, closed) { return error(invalid) }
}

fn scratch(parent string) !string {
	dir := os.join_path(parent, '.migration-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	return dir
}

// SQLite can create or change its shared-memory file even for read-only
// opens. Recover the WAL or hot journal on disposable private bytes only.
fn snapshot_db(source string, target string) ! {
	input := scratch(os.dir(target))!
	defer { os.rmdir_all(input) or {} }
	for suffix in ['', '-wal', '-journal'] {
		if suffix != '' && !present(source + suffix) { continue }
		regular(source + suffix)!
		snap := nativefs.snapshot_under(os.dir(source), [os.base(source) + suffix], max_file, none)!
		private_copy(os.join_path(input, 'input.sqlite' + suffix), snap.data.bytestr())!
	}
	mut original := storage.open_pi_file(input, 'input.sqlite', 'write')!
	defer { original.close() }
	mut converted := storage.open_pi_file(os.dir(target), os.base(target), 'create')!
	defer { converted.close() }
	converted.backup_from(original)!
	converted.exec('PRAGMA journal_mode=DELETE')!
}

struct Inventory {
mut:
	items map[string]string
	size  i64
}

// Snapshot data on both sides of conversion. The cache and discarded
// upload heads stay in the original until the cache is moved at the end.
fn (mut inv Inventory) walk(from string, to string, prefix []string) ! {
	if prefix.len > 64 { return error(invalid) }
	folder(from)!
	mut names := os.ls(from)!
	names.sort()
	for name in names {
		if !component(name) || inv.items.len >= 100_000 { return error(invalid) }
		mut parts := prefix.clone()
		parts << name
		key := parts.join('/')
		src := os.join_path(from, name)
		dst := os.join_path(to, name)
		if os.is_link(src) {
			$if windows {
				return error(invalid)
			} $else {
				if parts.len != 2 || parts[0] != 'plugin-sources' { return error(invalid) }
				link := os.readlink(src)!
				inv.items[key] = 'link:' + link
				if to != '' { os.symlink(link, dst)! }
				continue
			}
		}
		st := os.lstat(src)!
		kind := st.get_filetype()
		cache := key == 'cache'
		head := (parts.len == 2 && parts[0] == 'backup')
			|| (parts.len == 4 && parts[0] == 'workers' && parts[2] == 'backup')
		side := sidecars.any(name.ends_with('.sqlite' + it))
		if (cache && kind != .directory) || (side && kind != .regular) { return error(invalid) }
		keep := contracts.migration_copy(cache, side, head, name.ends_with('.json'))
		if (!keep && !side) || kind == .socket {
			inv.items[key] = 'omitted'
			continue
		}
		if kind == .directory {
			inv.items[key] = 'dir'
			if to != '' { os.mkdir(dst, mode: 0o700)! }
			inv.walk(src, if to != '' { dst } else { '' }, parts)!
			continue
		}
		if kind != .regular || st.nlink > 1 || st.size > max_file { return error(invalid) }
		inv.size += i64(st.size)
		if inv.size > 1024 * 1024 * 1024 { return error(invalid) }
		snap := nativefs.snapshot_under(from, [name], max_file, none)!
		body := snap.data.bytestr()
		inv.items[key] = model.sha(body)
		if !keep || to == '' { continue }
		if name.ends_with('.sqlite') {
			snapshot_db(src, dst)!
		} else {
			private_copy(dst, body)!
		}
	}
}
