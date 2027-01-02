module durable

// Persist the name and an opaque reference to a reviewed registration.
// Keep connection details and credentials out of this database.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.sqlite
import hashish.internal.storage
import os
import rand

const mcp_settings_file = '.hashstack/vroom-mcp-settings.sqlite'
const settings_refused = 'Server settings unavailable'

pub struct McpSelection {
pub:
	life     string
	revision string
	alias    string
	route    string
	phase    int
	fact     string
	epoch    string
	source   string
}

pub enum McpRouteOp {
	make = 1
	prepare
	activate
	alias
	mark
	commit
	settle
	retire
	removing
	finish
}

pub struct McpSettingsStore {
pub:
	root      string
	product   string
	workspace string
	server    string
}

pub fn valid_mcp_alias(alias string) bool {
	return alias == '' || (alias.runes().len <= 100 && text_ok(alias, 128, false))
}

fn (s McpSettingsStore) key() !string {
	if !roomfs.valid_product(s.product) || !model.valid_uuid(s.workspace) || !model.plan_id(s.server) {
		return error(settings_refused)
	}
	return model.sha([s.product, s.workspace, s.server].join('\x00'))
}

fn (v McpSelection) checksum(key string) string {
	mut parts := [key, v.life, v.revision, v.alias, v.route, v.phase.str(), v.fact, v.epoch]
	if v.source != '' { parts << v.source }
	return model.sha(parts.join('\x00'))
}

// The previous editor had a single committed row. Read it as live until
// its next write. Migrate atomically inside that writer, never on open.
fn route_schema(db &sqlite.Connection) !int {
	rows := db.query_limited("SELECT name FROM pragma_table_info('selections') ORDER BY cid", []string{}, 10, 2048)!
	names := rows.map(it[0])
	old := ['scope', 'life', 'revision', 'alias', 'route', 'checksum']
	if names == old { return 6 }
	mut extended := old.clone()
	extended << ['phase','fact','epoch']
	if names == extended { return 9 }
	extended << 'source'
	if names != extended { return error(settings_refused) }
	return 10
}

fn prepare_routes(db &sqlite.Connection, create bool) ! {
	if create {
		db.exec('CREATE TABLE IF NOT EXISTS selections(scope TEXT PRIMARY KEY NOT NULL,
			life TEXT NOT NULL, revision TEXT NOT NULL, alias TEXT NOT NULL, route TEXT NOT NULL,
			checksum TEXT NOT NULL, phase INTEGER NOT NULL, fact TEXT NOT NULL, epoch TEXT NOT NULL, source TEXT NOT NULL) WITHOUT ROWID;')!
	}
	columns := route_schema(db)!
	if columns == 6 {
		db.exec("ALTER TABLE selections ADD COLUMN phase INTEGER NOT NULL DEFAULT 0;
			ALTER TABLE selections ADD COLUMN fact TEXT NOT NULL DEFAULT '';
			ALTER TABLE selections ADD COLUMN epoch TEXT NOT NULL DEFAULT '';")!
	}
	if columns < 10 { db.exec("ALTER TABLE selections ADD COLUMN source TEXT NOT NULL DEFAULT '';")! }
}

fn settings_row(db &sqlite.Connection, key string, columns int) !McpSelection {
	extra := match columns {
		10 { ',phase,fact,epoch,source' }
		9 { ",phase,fact,epoch,''" }
		else { ",0,'','',''" }
	}
	source_bounds := if columns == 10 {
		" AND typeof(source)='text' AND length(CAST(source AS BLOB))<=71 AND instr(source,char(0))=0"
	} else { '' }
	bounds := if columns >= 9 {
		" AND typeof(phase)='integer' AND phase BETWEEN 0 AND 4
		AND typeof(fact)='text' AND length(CAST(fact AS BLOB))<=71 AND instr(fact,char(0))=0
		AND typeof(epoch)='text' AND length(CAST(epoch AS BLOB))<=36 AND instr(epoch,char(0))=0"
	} else { '' }
	rows := db.query_limited("SELECT life,revision,alias,route,checksum" + extra + " FROM selections
		WHERE scope=? AND typeof(life)='text' AND length(CAST(life AS BLOB))=36
		AND typeof(revision)='text' AND length(CAST(revision AS BLOB))=36
		AND typeof(alias)='text' AND length(CAST(alias AS BLOB))<=128 AND instr(alias,char(0))=0
		AND typeof(route)='text' AND length(CAST(route AS BLOB))=71
		AND typeof(checksum)='text' AND length(CAST(checksum AS BLOB))=71" + bounds + source_bounds + ' LIMIT 2',
		[key], 2, 640)!
	if rows.len == 0 {
		// A malformed row must not look like an empty slot.
		if db.query_limited('SELECT 1 FROM selections WHERE scope=? LIMIT 1', [key], 1, 8)!.len != 0 {
			return error(settings_refused)
		}
		return McpSelection{}
	}
	if rows.len != 1 || rows[0].len != 9 { return error(settings_refused) }
	r := rows[0]
	v := McpSelection{r[0], r[1], r[2], r[3], r[5].int(), r[6], r[7], r[8]}
	if !model.valid_uuid(v.life) || !model.valid_uuid(v.revision) || !valid_mcp_alias(v.alias)
		|| !model.valid_digest(v.route) { return error(settings_refused) }
	if v.source != '' && !model.valid_digest(v.source) { return error(settings_refused) }
	if v.phase == 4 && v.source == '' { return error(settings_refused) }
	if v.source == '' && v.phase == 0 && v.fact == '' && v.epoch == ''
		&& r[4] == model.sha([key, v.life, v.revision, v.alias, v.route].join('\x00')) {
		return McpSelection{...v, phase: 3, fact: v.route, epoch: v.life}
	}
	if v.phase !in [1,2,3,4] || !model.valid_uuid(v.epoch) || !model.valid_digest(v.fact)
		|| v.checksum(key) != r[4] { return error(settings_refused) }
	return v
}

// A missing database and a missing row both mean gone. Errors reading
// a present database are never permission to create a replacement.
pub fn (s McpSettingsStore) inspect() !McpSelection {
	key := s.key()!
	path := storage.private_sqlite_path(s.root, mcp_settings_file)!
	if !os.exists(path) { return McpSelection{} }
	mut db := storage.private_sqlite_reader(s.root, mcp_settings_file) or { return error(settings_refused) }
	defer { db.close() }
	db.exec('BEGIN;')!
	columns := route_schema(db) or {
		// A first make rolled back at the final policy check can leave a
		// SQLite file without a committed schema. Only that pristine state
		// is absent. An unrelated, dropped or invalid schema stays closed.
		empty := db.query_limited('SELECT 1 FROM pragma_schema_version
			WHERE schema_version=0 AND NOT EXISTS (SELECT 1 FROM sqlite_schema)',
			[]string{}, 1, 8) or { return error(settings_refused) }
		if empty.len == 1 { return McpSelection{} }
		return error(settings_refused)
	}
	return settings_row(db, key, columns) or { return error(settings_refused) }
}

pub fn (s McpSettingsStore) read() !McpSelection {
	v := s.inspect()!
	if v.phase != 3 || v.fact != v.route { return error(settings_refused) }
	return v
}

fn next_route(old McpSelection, source string, phase int, op McpRouteOp, alias string, route string, keep bool) !McpSelection {
	if phase < 0 { return error(settings_refused) }
	if phase == 0 { return McpSelection{} }
	create := op in [.make, .prepare]
	change := op == .commit
	key := if change || create { route } else { old.route }
	name := if create || op == .alias { alias } else { old.alias }
	if !valid_mcp_alias(name) || !model.valid_digest(key) { return error(settings_refused) }
	return McpSelection{
		source: if create { source } else { old.source }
		life: if create { rand.uuid_v4() } else { old.life }
		revision: rand.uuid_v4()
		alias: name
		route: key
		phase: phase
		fact: if create || op in [.activate, .settle] { key } else { old.fact }
		epoch: if create || (change && !keep) { rand.uuid_v4() } else { old.epoch }
	}
}

// Each durable boundary replaces the revision. A stale commit, settle or
// delete cannot affect a newer mark or a later life of the same server.
pub fn (s McpSettingsStore) step(old McpSelection, op McpRouteOp, alias string, route string,
	keep bool, current fn () bool) !McpSelection {
	return s.write_route(old, op, alias, route, keep, '', current)!
}

pub fn (s McpSettingsStore) make_source(alias string, route string, source string, current fn () bool) !McpSelection {
	if !model.valid_digest(source) { return error(settings_refused) }
	return s.write_route(McpSelection{}, .make, alias, route, false, source, current)!
}

fn (s McpSettingsStore) write_route(old McpSelection, op McpRouteOp, alias string, route string,
	keep bool, source string, current fn () bool) !McpSelection {
	key := s.key()!
	if !current() { return error(settings_refused) }
	create := op in [.make, .prepare]
	if !create && !os.exists(storage.private_sqlite_path(s.root, mcp_settings_file)!) { return error(settings_refused) }
	mut db := storage.private_sqlite_writer(s.root, mcp_settings_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; BEGIN IMMEDIATE;')!
	prepare_routes(db, create)!
	seen := settings_row(db, key, 10)!
	if old.source != '' && op in [.retire, .alias] { return error(settings_refused) }
	phase := if op in [.removing, .finish] {
		contracts.mcp_source_delete(seen.phase, old == seen, old.source != '', op == .finish)
	} else { contracts.mcp_route_step(seen.phase, int(op), old == seen) }
	next := next_route(old, source, phase, op, alias, route, keep)!
	if !current() { return error(settings_refused) }
	if create {
		add := db.prepare('INSERT INTO selections VALUES(?,?,?,?,?,?,?,?,?,?)')!
		defer { add.close() }
		add.insert_one([key, next.life, next.revision, next.alias, next.route, next.checksum(key),
			next.phase.str(), next.fact, next.epoch, next.source], settings_refused)!
	} else if op in [.retire, .finish] {
		remove := db.prepare('DELETE FROM selections WHERE scope=? AND life=? AND revision=?')!
		defer { remove.close() }
		remove.insert_one([key, old.life, old.revision], settings_refused)!
	} else {
		update := db.prepare('UPDATE selections SET revision=?,alias=?,route=?,checksum=?,phase=?,fact=?,epoch=?
			WHERE scope=? AND life=? AND revision=?')!
		defer { update.close() }
		update.insert_one([next.revision, next.alias, next.route, next.checksum(key), next.phase.str(),
			next.fact, next.epoch, key, old.life, old.revision], settings_refused)!
	}
	if settings_row(db, key, 10)! != next || !current() { return error(settings_refused) }
	db.commit()!
	return next
}

// Sign-in pointers are scoped by server life, connection epoch and user.
// A selected id is random, carries no authority and is not a credential.
fn account_row(db &sqlite.Connection, key string, owner string, row McpSelection) !string {
	has := db.query_limited("SELECT 1 FROM sqlite_schema WHERE name='selected_accounts' AND type='table'",
		[]string{}, 1, 8)!
	if has.len == 0 { return '' }
	rows := db.query_limited('SELECT slot FROM selected_accounts WHERE scope=? AND owner=? AND life=?
		AND epoch=? LIMIT 2', [key, owner, row.life, row.epoch], 2, 128)!
	if rows.len == 0 { return '' }
	if rows.len != 1 || rows[0].len != 1 || !valid_account_slot(row, rows[0][0]) {
		return error(settings_refused)
	}
	return rows[0][0]
}

pub fn (s McpSettingsStore) account(principal string, row McpSelection) !string {
	if !model.valid_principal(principal) || row.life == '' { return error(settings_refused) }
	mut db := storage.private_sqlite_reader(s.root, mcp_settings_file)!
	defer { db.close() }
	return account_row(db, s.key()!, model.sha(principal), row)!
}

pub fn (s McpSettingsStore) select_account(principal string, row McpSelection, expected string, slot string,
	current fn () bool) ! {
	s.publish_account(principal, row, expected, slot, current, none)!
}

// The optional writer can only publish a slot registered before the vault operation.
pub fn (s McpSettingsStore) publish_account(principal string, row McpSelection, expected string, slot string,
	current fn () bool, write ?fn () !) ! {
	if !model.valid_principal(principal) || !valid_account_slot(row, slot)
		|| row.phase != 3 || row.fact != row.route || !current() { return error(settings_refused) }
	key := s.key()!
	owner := model.sha(principal)
	mut db := storage.private_sqlite_writer(s.root, mcp_settings_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; BEGIN IMMEDIATE;')!
	if settings_row(db, key, route_schema(db)!)! != row || account_row(db, key, owner, row)! != expected {
		return error(settings_refused)
	}
	if writer := write {
		if !registered_slot(db, key, owner, row, slot)! || !current() { return error(settings_refused) }
		writer()!
	}
	db.exec('CREATE TABLE IF NOT EXISTS selected_accounts(scope TEXT NOT NULL, owner TEXT NOT NULL,
		life TEXT NOT NULL, epoch TEXT NOT NULL, slot TEXT NOT NULL, PRIMARY KEY(scope,owner,life,epoch)) WITHOUT ROWID;')!
	change := db.prepare('INSERT INTO selected_accounts VALUES(?,?,?,?,?)
		ON CONFLICT(scope,owner,life,epoch) DO UPDATE SET slot=excluded.slot')!
	defer { change.close() }
	change.insert_one([key, owner, row.life, row.epoch, slot], settings_refused)!
	if account_row(db, key, owner, row)! != slot || !current() { return error(settings_refused) }
	db.commit()!
}
