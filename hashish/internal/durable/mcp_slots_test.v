module durable

import hashish.internal.model
import hashish.internal.storage
import os
import rand

fn slots_store() !McpSettingsStore {
	root := os.join_path(os.temp_dir(), 'slot-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return McpSettingsStore{root,'orders',rand.uuid_v4(),'source'}
}

fn slots_live() bool { return true }

@[heap]
struct TestVault {
mut:
	kept map[string]bool
	refuse bool
}

fn (mut q TestVault) erase(_ McpSelection, slot string) ! {
	if q.refuse { return error('Vault unavailable') }
	q.kept.delete(slot)
}

fn test_recover_slot_reservations() ! {
	store := slots_store()!
	defer { os.rmdir_all(store.root) or {} }
	owner := model.sha('principal')
	other := model.sha('other')
	row := store.make_source('cloud', model.sha('a'), model.sha('cloud'), slots_live)!
	mut vault := &TestVault{}
	first := '1/' + rand.uuid_v4()
	second := '2/' + rand.uuid_v4()
	store.reserve_slot(owner, row, first)!
	store.publish_account(owner, row, '', first, slots_live, fn [mut vault, first] () ! {
		vault.kept[first] = true
	})!
	assert store.tracks_slot(owner, row, first)!
	assert store.collect_slots(owner, vault.erase)! == 0
	store.reserve_slot(owner, row, second)!
	mut committed := true
	store.publish_account(owner, row, first, second, slots_live, fn [mut vault, second] () ! {
		vault.kept[second] = true
		return error('Interrupted')
	}) or { committed = false }
	assert !committed
	assert store.account(owner, row)! == first && vault.kept.len == 2
	assert store.collect_slots(other, vault.erase)! == 0 && vault.kept.len == 2
	vault.refuse = true
	if _ := store.collect_slots(owner, vault.erase) { assert false }
	vault.refuse = false
	assert store.collect_slots(owner, vault.erase)! == 1
	assert vault.kept.keys() == [first]
	assert !store.tracks_slot(owner, row, second)!
	// A sweep can preempt an unpublished reservation. The writer must
	// fail before touching the vault even when the revision still matches.
	committed = true
	store.publish_account(owner, row, first, second, slots_live, fn [mut vault, second] () ! {
		vault.kept[second] = true
	}) or { committed = false }
	assert !committed && vault.kept.keys() == [first]
	changed := store.step(row, .mark, '', '', false, slots_live)!
	assert store.collect_slots(owner, vault.erase)! == 0 && vault.kept.keys() == [first]
	next := store.step(changed, .commit, '', model.sha('b'), false, slots_live)!
	assert store.collect_slots(owner, vault.erase)! == 1 && vault.kept.len == 0
	assert store.collect_slots(owner, vault.erase)! == 0
	assert store.account(owner, next)! == ''
	println('PASS interrupted slot publication, active selection, other user, vault retry, reservation race and move')
}

fn test_managed_removal_stays_closed() ! {
	store := slots_store()!
	defer { os.rmdir_all(store.root) or {} }
	owner := model.sha('plugin')
	a := model.sha('a')
	live := store.make_source('cloud', a, owner, slots_live)!
	assert live.source == owner
	for op in [McpRouteOp.finish, .retire, .alias] {
		if _ := store.step(live, op, '', '', false, slots_live) { assert false }
	}
	closing := store.step(live, .removing, '', '', false, slots_live)!
	assert closing.phase == 4 && closing.source == owner
	if _ := store.read() { assert false }
	for op in [McpRouteOp.mark, .removing, .settle, .activate, .alias, .retire] {
		if _ := store.step(closing, op, '', '', false, slots_live) { assert false }
	}
	store.step(closing, .finish, '', '', false, slots_live)!
	later := store.make_source('next', a, owner, slots_live)!
	if _ := store.step(closing, .finish, '', '', false, slots_live) { assert false }
	assert store.read()! == later && live.life != later.life
	mut db := storage.private_sqlite_writer(store.root, mcp_settings_file)!
	db.exec("UPDATE selections SET source='';")!
	db.close()
	if _ := store.inspect() { assert false }
	println('PASS deletion fence, retry by life and refusal after binding removal')
}

fn test_previous_route_schema() ! {
	store := slots_store()!
	defer { os.rmdir_all(store.root) or {} }
	row := store.step(McpSelection{}, .make, 'ordinary', model.sha('a'), false, slots_live)!
	mut db := storage.private_sqlite_writer(store.root, mcp_settings_file)!
	db.exec('CREATE TABLE old AS SELECT scope,life,revision,alias,route,checksum,phase,fact,epoch FROM selections;
		DROP TABLE selections; ALTER TABLE old RENAME TO selections;')!
	db.close()
	assert store.read()! == row && row.source == ''
	renamed := store.step(row, .alias, 'new', '', false, slots_live)!
	assert renamed.alias == 'new' && renamed.source == '' && renamed.epoch == row.epoch
	for prefix in ['-1','1.0','+3','0','9223372036854775808','01','99999999999999999999999999'] {
		assert mcp_slot_version(prefix + '/' + rand.uuid_v4()) == 0
	}
	assert mcp_slot_version('1/' + rand.uuid_v4()) == 1
	println('PASS nine-column schema migration and strict generation parsing')
}
