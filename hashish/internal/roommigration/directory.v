module roommigration

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import hashish.internal.storage
import json2
import os
import time

const mark = '.migrated'
const server_db = 'server/store.sqlite'
const missing = "Installation holds no Pi's data (no server/store.sqlite)"
const staged = 'Installation holds data staged by a restore'
const busy = 'Stop the server and supervisor before migrating'
const conflict = 'Ambiguous or incomplete migration. Check the installation, staging directory and backup'
const pre_reset = 'Pre-reset Pi Roam installation. Please convert it first with pi-roam migrate or hashish vroom migrate'

fn inspect(parent string, data string) ! {
	path := storage.local(data, server_db)!
	if !present(path) { return }
	dir := scratch(parent)!
	defer { os.rmdir_all(dir) or {} }
	snapshot_db(path, os.join_path(dir, 'store.sqlite'))!
	mut db := storage.open_pi_file(dir, 'store.sqlite', 'read')!
	defer { db.close() }
	s := Store{ db: db }
	for name in ['chord_store_schema', 'chord_tables'] {
		if !s.exists("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", [name])! {
			return
		}
	}
	if s.exists('SELECT 1 FROM chord_store_schema WHERE singleton=1 AND version=3', [])!
		&& s.exists('SELECT 1 FROM chord_tables', [])! {
		return error(pre_reset)
	}
}

fn stopped(data string) ! {
	folder(data)!
	path := storage.local(data, server_db)!
	mut running := false
	for endpoint in ['server.sock', 'supervisor.sock', 'server.key', 'supervisor.key'] {
		if present(os.join_path(data, endpoint)) { running = true }
	}
	restore := present(os.join_path(data, 'staged'))
	if !contracts.migration_source(present(path), running, restore, !os.is_link(data)) {
		if restore { return error(staged) }
		if running { return error(busy) }
		return error(missing)
	}
	regular(path)!
}

fn store_names(data string) ![]string {
	stopped(data)!
	mut paths := [server_db]
	workers := storage.local(data, 'workers')!
	if present(workers) {
		folder(workers)!
		mut names := os.ls(workers)!
		names.sort()
		for name in names {
			if !component(name) { return error(invalid) }
			part := 'workers/' + name + '/store.sqlite'
			file := storage.local(data, part)!
			if !present(file) { continue }
			regular(file)!
			if paths.len >= 1024 { return error(invalid) }
			paths << part
		}
	}
	return paths
}

fn convert_one(path string, info Catalog) ![]string {
	mut db := storage.open_pi_file(os.dir(path), 'store.sqlite', 'write')!
	defer { db.close() }
	mut store := Store{ db: db, info: info }
	store.convert()!
	return store.lines
}

fn verify_one(path string, info Catalog) ! {
	mut db := storage.open_pi_file(os.dir(path), 'store.sqlite', 'read')!
	defer { db.close() }
	mut store := Store{ db: db, info: info }
	store.verify()!
}

fn finish(data string, backup string) ! {
	old := storage.local(backup, 'cache')!
	cache := storage.local(data, 'cache')!
	if present(old) {
		folder(old)!
		if present(cache) { return error(conflict) }
		os.rename(old, cache)!
	}
	marker := storage.local(data, mark)!
	regular(marker)!
	os.rm(marker)!
}

fn backup_name(name string, backup string) bool {
	prefix := name + '.pre-reset-'
	if !backup.starts_with(prefix) { return false }
	stamp := backup[prefix.len..]
	return stamp.len == 15 && stamp[8] == `-` && stamp[..8].bytes().all(it.is_digit())
		&& stamp[9..].bytes().all(it.is_digit())
}

// Pi's marker is empty. Accept it only with an unambiguous sibling
// backup. A Vroom marker binds both snapshots and the backup name.
fn seal(data string) !string {
	mut inv := Inventory{}
	inv.walk(data, '', [])!
	return inv.checksum()
}

fn (inv Inventory) checksum() string {
	mut entries := []string{}
	for path, sum in inv.items {
		if path !in [mark, 'cache'] { entries << path + '\x00' + sum }
	}
	entries.sort()
	return model.sha(entries.join('\x00'))
}

fn resume(parent string, name string, pending bool) ! {
	data := os.join_path(parent, name)
	which := if pending { name + '.migrating' } else { name }
	converted := os.join_path(parent, which)
	marker := storage.local(converted, mark)!
	regular(marker)!
	snap := nativefs.snapshot_under(converted, [mark], 512, none)!
	fields := snap.data.bytestr().split('\n')
	checksum := seal(converted)!
	mut saved := ''
	if snap.data.len == 0 {
		for candidate in os.ls(parent)! {
			if !backup_name(name, candidate) { continue }
			if saved != '' { return error(conflict) }
			saved = candidate
		}
	} else if fields.len == 3 && fields[1] == checksum {
		saved = fields[0]
	}
	if !backup_name(name, saved) { return error(conflict) }
	backup := storage.local(parent, saved)!
	if snap.data.len != 0 && fields[2] != seal(backup)! { return error(conflict) }
	paths := store_names(converted)!
	info := catalog()!
	for path in paths { verify_one(storage.local(converted, path)!, info)! }
	if !contracts.migration_resume(present(marker), paths.len > 0, !pending || !present(data),
		paths == store_names(backup)!) {
		return error(conflict)
	}
	if pending { nativefs.move_recovery_directory(parent, which, name)! }
	finish(data, backup)!
}

fn migrate(parent string, name string, apply bool) !json2.Any {
	data := storage.local(parent, name)!
	stage := name + '.migrating'
	converted := storage.local(parent, stage)!
	if !present(data) && !present(converted) { return error(missing) }
	step := contracts.migration_step(present(data), present(converted), present(os.join_path(converted, mark)),
		present(os.join_path(data, mark)), apply)
	mut stores := []json2.Any{}
	if step == 0 { return error(conflict) }
	if step != 1 {
		resume(parent, name, step == 2)!
		return json2.Any({
			'stores': json2.Any(stores)
		})
	}
	paths := store_names(data)!
	info := catalog()!
	os.mkdir(converted, mode: 0o700)!
	mut retained := false
	defer { if !retained { os.rmdir_all(converted) or {} } }
	mut before := Inventory{}
	before.walk(data, converted, [])!
	if store_names(converted)! != paths { return error(invalid) }
	for path in paths {
		lines := convert_one(storage.local(converted, path)!, info)!
		stores << json2.Any({
			'store': json2.Any(path)
			'lines': json2.Any(model.strings_any(lines))
		})
	}
	mut checked := 0
	for path in paths {
		verify_one(storage.local(converted, path)!, info)!
		checked++
	}
	mut result := {
		'stores': json2.Any(stores)
	}
	if !apply {
		os.rmdir_all(converted)!
		retained = true
		return json2.Any(result)
	}
	stamp := time.utc().format_ss().replace('-', '').replace(':', '').replace(' ', '-')
	saved := name + '.pre-reset-' + stamp
	backup := storage.local(parent, saved)!
	checksum := seal(converted)!
	mut after := Inventory{}
	after.walk(data, '', [])!
	stopped(data)!
	if !contracts.migration_publish(apply, paths.len, checked, before.items == after.items,
		backup_name(name, saved) && !present(backup)) {
		return error(conflict)
	}
	private_copy(os.join_path(converted, mark), saved + '\n' + checksum + '\n' + before.checksum())!
	retained = true
	nativefs.move_recovery_directory(parent, name, saved)!
	nativefs.move_recovery_directory(parent, stage, name)!
	finish(data, backup)!
	result['backup'] = backup
	return json2.Any(result)
}

// Local, operator-only. Never include SQL, values, plugin paths or
// underlying filesystem errors in a public refusal.
pub fn command(root string, name string, check bool, apply bool) !json2.Any {
	if root == '' || root.contains('\x00') || !component(name) || name.len > 128 || (check && apply) {
		return error(invalid)
	}
	parent := os.abs_path(root)
	nativefs.check_service_dir(parent)!
	data := storage.local(parent, name)!
	if check {
		inspect(parent, data) or {
			if err.msg() == pre_reset { return error(pre_reset) }
			return error(invalid)
		}
		return json2.Any({
			'compatible': json2.Any(true)
		})
	}
	return migrate(parent, name, apply) or {
		if err.msg() in [missing, staged, busy, conflict, unknown, wrong_schema, behind, live_task] {
			return error(err.msg())
		}
		return error(invalid)
	}
}
