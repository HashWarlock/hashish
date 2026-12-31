module durable

// The product database holds a journal of random slot IDs, never bearer
// material. Register before writing the vault. A sweep shares the SQL
// writer with publication so it cannot delete a key about to become live.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.sqlite
import hashish.internal.storage
import os

pub fn mcp_slot_version(slot string) i64 {
	prefix, id := slot.split_once('/') or { return 0 }
	if !model.valid_uuid(id) || prefix.len !in 1 .. 20 || !prefix.bytes().all(it.is_digit()) {
		return 0
	}
	version := prefix.i64()
	return if version > 0 && version.str() == prefix { version } else { i64(0) }
}

fn valid_account_slot(row McpSelection, slot string) bool {
	if slot == 'out' { return true }
	return if row.source == '' { model.valid_uuid(slot) } else { mcp_slot_version(slot) > 0 }
}

fn registered_slot(db &sqlite.Connection, key string, owner string, row McpSelection, slot string) !bool {
	rows := db.query_limited('SELECT 1 FROM account_slots WHERE scope=? AND owner=? AND slot=?
		AND life=? AND epoch=? AND route=? LIMIT 1', [key, owner, slot, row.life, row.epoch, row.route], 1, 8)!
	return rows.len == 1
}

pub fn (s McpSettingsStore) tracks_slot(principal string, row McpSelection, slot string) !bool {
	if !model.valid_principal(principal) { return error(settings_refused) }
	mut db := storage.private_sqlite_reader(s.root, mcp_settings_file)!
	defer { db.close() }
	if db.query_limited("SELECT 1 FROM sqlite_schema WHERE name='account_slots' AND type='table'",
		[]string{}, 1, 8)!.len == 0 { return false }
	return registered_slot(db, s.key()!, model.sha(principal), row, slot)!
}

pub fn (s McpSettingsStore) reserve_slot(principal string, row McpSelection, slot string) ! {
	if !model.valid_principal(principal) || slot == 'out' || !valid_account_slot(row, slot)
		|| row.phase != 3 || row.fact != row.route { return error(settings_refused) }
	key := s.key()!
	mut db := storage.private_sqlite_writer(s.root, mcp_settings_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; BEGIN IMMEDIATE;')!
	if settings_row(db, key, route_schema(db)!)! != row { return error(settings_refused) }
	db.exec('CREATE TABLE IF NOT EXISTS account_slots(scope TEXT NOT NULL, owner TEXT NOT NULL,
		slot TEXT NOT NULL, life TEXT NOT NULL, epoch TEXT NOT NULL, route TEXT NOT NULL,
		PRIMARY KEY(scope,owner,slot)) WITHOUT ROWID;')!
	add := db.prepare('INSERT INTO account_slots VALUES(?,?,?,?,?,?)')!
	defer { add.close() }
	add.insert_one([key, model.sha(principal), slot, row.life, row.epoch, row.route], settings_refused)!
	db.commit()!
}

// A crash between a vault operation and SQL commit leaves its reservation.
// One pass visits at most 32 entries. Successful erasures leave the journal,
// failed erasures remain for the next pass. Never call product code in erase.
pub fn (s McpSettingsStore) collect_slots(principal string, erase fn (McpSelection, string) !) !int {
	if !model.valid_principal(principal) { return error(settings_refused) }
	key := s.key()!
	if !os.exists(storage.private_sqlite_path(s.root, mcp_settings_file)!) { return 0 }
	owner := model.sha(principal)
	mut db := storage.private_sqlite_writer(s.root, mcp_settings_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; BEGIN IMMEDIATE;')!
	if db.query_limited("SELECT 1 FROM sqlite_schema WHERE name='account_slots' AND type='table'",
		[]string{}, 1, 8)!.len == 0 { return 0 }
	row := settings_row(db, key, route_schema(db)!)!
	active := account_row(db, key, owner, row)!
	rows := db.query_limited('SELECT slot,life,epoch,route FROM account_slots
		WHERE scope=? AND owner=? ORDER BY slot LIMIT 32', [key,owner], 32, 8192)!
	remove := db.prepare('DELETE FROM account_slots WHERE scope=? AND owner=? AND slot=?')!
	defer { remove.close() }
	mut done := 0
	mut missed := false
	for item in rows {
		if item.len != 4 || (!model.valid_uuid(item[0]) && mcp_slot_version(item[0]) == 0)
			|| !model.valid_uuid(item[1]) || !model.valid_uuid(item[2]) || !model.valid_digest(item[3]) {
			return error(settings_refused)
		}
		if !contracts.mcp_slot_collect(row.life == item[1], row.epoch == item[2], active == item[0], row.phase) {
			continue
		}
		candidate := McpSelection{life: item[1], epoch: item[2], route: item[3]}
		erase(candidate, item[0]) or { missed = true; continue }
		remove.insert_one([key,owner,item[0]], settings_refused)!
		done++
	}
	db.commit()!
	if missed { return error(settings_refused) }
	return done
}
