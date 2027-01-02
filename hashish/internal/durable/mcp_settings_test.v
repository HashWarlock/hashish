module durable

import hashish.internal.model
import hashish.internal.storage
import os
import rand

fn settings_db_sample() !McpSettingsStore {
	root := os.join_path(os.temp_dir(), 'settings-store-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return McpSettingsStore{root,'orders',rand.uuid_v4(),'sample'}
}

fn route_always() bool { return true }

fn legacy_settings(s McpSettingsStore) !McpSelection {
	key := s.key()!
	v := McpSelection{life: rand.uuid_v4(), revision: rand.uuid_v4(), alias: 'legacy', route: model.sha('a')}
	sum := model.sha([key, v.life, v.revision, v.alias, v.route].join('\x00'))
	mut db := storage.private_sqlite_writer(s.root, mcp_settings_file)!
	defer { db.close() }
	db.exec('BEGIN IMMEDIATE; CREATE TABLE IF NOT EXISTS selections(scope TEXT PRIMARY KEY NOT NULL,
		life TEXT NOT NULL, revision TEXT NOT NULL, alias TEXT NOT NULL, route TEXT NOT NULL, checksum TEXT NOT NULL)
		WITHOUT ROWID;')!
	add := db.prepare('INSERT INTO selections VALUES(?,?,?,?,?,?)')!
	defer { add.close() }
	add.insert_one([key,v.life,v.revision,v.alias,v.route,sum], 'legacy insert')!
	db.commit()!
	return McpSelection{...v, phase: 3, fact: v.route, epoch: v.life}
}

fn test_route_migration_and_corrupt_state() ! {
	s := settings_db_sample()!
	defer { os.rmdir_all(s.root) or {} }
	other := McpSettingsStore{...s, workspace: rand.uuid_v4()}
	old := legacy_settings(s)!
	sibling := legacy_settings(other)!
	assert s.read()! == old
	if _ := s.step(old, .alias, 'wrong', '', false, fn () bool { return false }) { assert false }
	assert s.read()! == old
	updated := s.step(old, .alias, 'updated', '', false, route_always)!
	assert updated.life == old.life && updated.revision != old.revision && updated.epoch == old.epoch
	assert other.read()! == sibling
	assert s.read()! == updated
	mut db := storage.private_sqlite_writer(s.root, mcp_settings_file)!
	db.exec("UPDATE selections SET fact=route,epoch=life,phase=2 WHERE alias='updated';")!
	db.close()
	if _ := s.inspect() { assert false }
	if _ := s.step(McpSelection{}, .make, '', model.sha('b'), false, route_always) { assert false }
	assert other.read()! == sibling
	println('PASS legacy migration, unrelated workspace, tamper refusal and no replacement')
}

fn test_route_recovery_and_account_epochs() ! {
	s := settings_db_sample()!
	defer { os.rmdir_all(s.root) or {} }
	a := model.sha('a')
	b := model.sha('b')
	owner := model.sha('editor')
	other := model.sha('second')
	v := s.step(McpSelection{}, .make, 'reports', a, false, route_always)!
	slot := rand.uuid_v4()
	s.select_account(owner, v, '', slot, route_always)!
	assert s.account(other, v)! == ''
	mut success := true
	s.select_account(owner, v, '', 'out', route_always) or { success = false }
	assert !success && s.account(owner, v)! == slot
	mark := s.step(v, .mark, '', '', false, route_always)!
	if _ := s.read() { assert false }
	if _ := s.step(v, .retire, '', '', false, route_always) { assert false }
	retry := s.step(mark, .mark, '', '', false, route_always)!
	if _ := s.step(mark, .settle, '', '', false, route_always) { assert false }
	unchanged := s.step(retry, .settle, '', '', false, route_always)!
	assert unchanged.epoch == v.epoch && s.account(owner, unchanged)! == slot
	moving := s.step(unchanged, .mark, '', '', false, route_always)!
	moved := s.step(moving, .commit, '', b, false, route_always)!
	assert moved.fact == a && moved.route == b && moved.epoch != v.epoch
	if _ := s.read() { assert false }
	if _ := s.step(moving, .settle, '', '', false, route_always) { assert false }
	ready := s.step(moved, .settle, '', '', false, route_always)!
	assert ready.fact == b && ready.route == b && s.account(owner, ready)! == ''
	next := s.step(ready, .mark, '', '', false, route_always)!
	back := s.step(next, .commit, '', a, false, route_always)!
	final_row := s.step(back, .settle, '', '', false, route_always)!
	assert final_row.route == a && final_row.epoch != v.epoch && s.account(owner, final_row)! == ''
	success = true
	s.select_account(owner, v, slot, 'out', route_always) or { success = false }
	assert !success
	s.step(final_row, .retire, '', '', false, route_always)!
	assert s.inspect()!.phase == 0
	if _ := s.step(final_row, .mark, '', '', false, route_always) { assert false }
	println('PASS stale settlement, stale sign-in, scoped slots, A-B-A and retired server')
}

fn test_first_make_rollback_only_accepts_a_pristine_store() ! {
	s := settings_db_sample()!
	defer { os.rmdir_all(s.root) or {} }
	mut count := 0
	if _ := s.step(McpSelection{}, .make, 'files', model.sha('a'), false, fn [mut count] () bool {
		count++
		return count == 1
	}) { assert false }
	assert s.inspect()!.phase == 0
	created := s.step(McpSelection{}, .make, 'files', model.sha('a'), false, route_always)!
	assert s.read()! == created
	mut db := storage.private_sqlite_writer(s.root, mcp_settings_file)!
	db.exec('DROP TABLE selections;')!
	db.close()
	if _ := s.inspect() { assert false }
	println('PASS pristine rollback, first-make retry and refusal after schema loss')
}
