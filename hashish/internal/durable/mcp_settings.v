module durable

// Persist the name and an opaque reference to a reviewed registration.
// Keep connection details and credentials out of this database.
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.sqlite
import hashish.internal.storage
import rand

const mcp_settings_file = '.hashstack/vroom-mcp-settings.sqlite'
const settings_refused = 'Server settings unavailable'

pub struct McpSelection {
pub:
	life     string
	revision string
	alias    string
	route    string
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
	return model.sha([key, v.life, v.revision, v.alias, v.route].join('\x00'))
}

fn settings_row(db &sqlite.Connection, key string) !McpSelection {
	rows := db.query_limited("SELECT life, revision, alias, route, checksum FROM selections
		WHERE scope=? AND typeof(life)='text' AND length(CAST(life AS BLOB))=36
		AND typeof(revision)='text' AND length(CAST(revision AS BLOB))=36
		AND typeof(alias)='text' AND length(CAST(alias AS BLOB))<=128 AND instr(alias,char(0))=0
		AND typeof(route)='text' AND length(CAST(route AS BLOB))=71
		AND typeof(checksum)='text' AND length(CAST(checksum AS BLOB))=71 LIMIT 2", [key], 2, 512)!
	if rows.len != 1 || rows[0].len != 5 { return error(settings_refused) }
	r := rows[0]
	v := McpSelection{r[0], r[1], r[2], r[3]}
	if !model.valid_uuid(v.life) || !model.valid_uuid(v.revision) || !valid_mcp_alias(v.alias)
		|| !model.valid_digest(v.route) || v.checksum(key) != r[4] { return error(settings_refused) }
	return v
}

pub fn (s McpSettingsStore) read() !McpSelection {
	key := s.key()!
	mut db := storage.private_sqlite_reader(s.root, mcp_settings_file) or { return error(settings_refused) }
	defer { db.close() }
	return settings_row(db, key) or { return error(settings_refused) }
}

// A zero expected value is create-only. Reopening or repairing an existing
// server must never re-seed its life or silently discard the saved choice.
pub fn (s McpSettingsStore) write(expected McpSelection, alias string, route string, current fn () bool) !McpSelection {
	key := s.key()!
	if !valid_mcp_alias(alias) || !model.valid_digest(route) || !current() { return error(settings_refused) }
	mut db := storage.private_sqlite_writer(s.root, mcp_settings_file)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; BEGIN IMMEDIATE;')!
	create := expected == McpSelection{}
	life := if create { rand.uuid_v4() } else { expected.life }
	next := McpSelection{life, rand.uuid_v4(), alias, route}
	if create {
		db.exec('CREATE TABLE IF NOT EXISTS selections(scope TEXT PRIMARY KEY NOT NULL,
			life TEXT NOT NULL, revision TEXT NOT NULL, alias TEXT NOT NULL, route TEXT NOT NULL,
			checksum TEXT NOT NULL) WITHOUT ROWID;')!
		add := db.prepare('INSERT INTO selections VALUES(?,?,?,?,?,?)')!
		defer { add.close() }
		add.insert_one([key, life, next.revision, alias, route, next.checksum(key)], settings_refused)!
	} else {
		if settings_row(db, key)! != expected || !current() { return error(settings_refused) }
		update := db.prepare('UPDATE selections SET revision=?,alias=?,route=?,checksum=?
			WHERE scope=? AND life=? AND revision=?')!
		defer { update.close() }
		update.insert_one([next.revision, alias, route, next.checksum(key), key, life,
			expected.revision], settings_refused)!
	}
	if settings_row(db, key)! != next || !current() { return error(settings_refused) }
	db.commit()!
	return next
}
