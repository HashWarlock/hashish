module durable

// Pi's files-kind and files-store switches (MIT, docs/vroom/PI-LICENSE).
// A product owns the switches, independent of worker lifetime. No server
// definition, address, credential or response is stored in this database.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.sqlite
import hashish.internal.storage
import json2
import rand
import sync

const mcp_switch_db = '.hashstack/vroom-mcp-files.sqlite'
const mcp_switch_issue = 'MCP file policy unavailable'

@[noinit]
pub struct McpFilePolicy {
	listeners &McpFileListeners
	root      string
	principal string
	product   string
	grant     fn (string, string, string) i64 @[required]
	view      ?fn () !McpFileSettings
	path      []string
}

// Mounted workers share the owner's policy handle. Stop active
// sessions immediately on a committed change. Other processes still
// check the durable revision on every operation and before each send.
struct McpFileWatch {
	path []string
	stop fn () @[required]
}

struct McpFileListeners {
mut:
	gate    &sync.Mutex = sync.new_mutex()
	entries map[string]McpFileWatch
}

pub fn (p McpFilePolicy) on_change(stop fn ()) !string {
	mut listeners := p.listeners
	listeners.gate.lock()
	defer { listeners.gate.unlock() }
	if listeners.entries.len >= 256 { return error(mcp_switch_issue) }
	id := rand.uuid_v4()
	listeners.entries[id] = McpFileWatch{p.path, stop}
	return id
}

pub fn (p McpFilePolicy) unsubscribe(id string) {
	mut listeners := p.listeners
	listeners.gate.lock()
	defer { listeners.gate.unlock() }
	listeners.entries.delete(id)
}

fn (p McpFilePolicy) changed(at string) {
	mut listeners := p.listeners
	listeners.gate.lock()
	callbacks := listeners.entries.values()
	listeners.gate.unlock()
	for watch in callbacks {
		if at == '' || at in watch.path { watch.stop() }
	}
}

pub struct McpFileSettings {
pub:
	revision     string
	machine_file bool = true
	project_file bool
	locked       bool
	grant        i64
}

// The caller supplies a read-only grant lookup with positive,
// non-recycled generations for read, edit and policy. Provision the
// row once. Reopening after a restart must never seed new defaults.
pub fn open_mcp_file_policy(root string, principal string, product string, create bool,
	grant fn (string, string, string) i64) !McpFilePolicy {
	if !model.valid_principal(principal) || !roomfs.valid_product(product) {
		return error(mcp_switch_issue)
	}
	p := McpFilePolicy{listeners: &McpFileListeners{}, root: root, principal: principal, product: product, grant: grant}
	if create { p.seed() or { return error(mcp_switch_issue) } }
	p.read()!
	return p
}

pub fn (p McpFilePolicy) scope() (string, string) {
	return p.principal, p.product
}

fn (p McpFilePolicy) right(action string) i64 {
	return p.grant(p.principal, p.product, action)
}

fn (v McpFileSettings) sum(product string) string {
	return model.sha([product, v.revision, v.machine_file.str(), v.project_file.str(), v.locked.str()].join('\x00'))
}

fn (p McpFilePolicy) seed() ! {
	epoch := p.right('policy')
	if epoch <= 0 || p.right('read') <= 0 { return error(mcp_switch_issue) }
	mut db := storage.private_sqlite_writer(p.root, mcp_switch_db)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; BEGIN IMMEDIATE;
		CREATE TABLE IF NOT EXISTS file_switches(product TEXT PRIMARY KEY NOT NULL, revision TEXT NOT NULL,
		machine INTEGER NOT NULL, project INTEGER NOT NULL, locked INTEGER NOT NULL, checksum TEXT NOT NULL) WITHOUT ROWID;')!
	v := McpFileSettings{ revision: rand.uuid_v4() }
	insert := db.prepare('INSERT INTO file_switches VALUES(?,?,1,0,0,?)')!
	defer { insert.close() }
	insert.insert_one([p.product, v.revision, v.sum(p.product)], mcp_switch_issue)!
	if epoch != p.right('policy') || p.right('read') <= 0 { return error(mcp_switch_issue) }
	db.commit()!
}

fn (p McpFilePolicy) row(db &sqlite.Connection, grant i64) !McpFileSettings {
	rows := db.query_limited("SELECT revision, machine, project, locked, checksum FROM file_switches
		WHERE product=? AND typeof(revision)='text' AND length(CAST(revision AS BLOB))=36 AND instr(revision,char(0))=0
		AND typeof(machine)='integer' AND typeof(project)='integer' AND typeof(locked)='integer'
		AND typeof(checksum)='text' AND length(CAST(checksum AS BLOB))=71 LIMIT 2", [p.product], 2, 256)!
	if rows.len != 1 || rows[0].len != 5 || rows[0][1..4].any(it !in ['0', '1']) {
		return error(mcp_switch_issue)
	}
	r := rows[0]
	v := McpFileSettings{r[0], r[1] == '1', r[2] == '1', r[3] == '1', grant}
	if v.sum(p.product) != r[4] { return error(mcp_switch_issue) }
	return v
}

pub fn (p McpFilePolicy) read() !McpFileSettings {
	if view := p.view { return view()! }
	epoch := p.right('read')
	if epoch <= 0 { return error(mcp_switch_issue) }
	mut db := storage.private_sqlite_reader(p.root, mcp_switch_db) or { return error(mcp_switch_issue) }
	defer { db.close() }
	v := p.row(db, epoch) or { return error(mcp_switch_issue) }
	if epoch != p.right('read') { return error(mcp_switch_issue) }
	return v
}

fn next_switch(data map[string]json2.Any, name string, previous bool) !bool {
	value := data[name] or { json2.Any(false) }
	if value !is bool { return error(mcp_switch_issue) }
	return contracts.mcp_file_value(previous, name in data, value)
}

// Decode bounded JSON with the durable reader's member, depth and
// duplicate checks. Never put the submitted text into errors.
pub fn mcp_file_object(text string) !map[string]json2.Any {
	if text.len > 262144 { return error(mcp_switch_issue) }
	raw := doc_json(text) or { return error(mcp_switch_issue) }
	if raw !is map[string]json2.Any { return error(mcp_switch_issue) }
	return raw.as_map()
}

fn (p McpFilePolicy) update(revision string, text string, policy bool) !McpFileSettings {
	if p.view != none || text.len > 4096 || revision.len != 36 { return error(mcp_switch_issue) }
	grant := p.right('read')
	right := if policy { 'policy' } else { 'edit' }
	epoch := p.right(right)
	if grant <= 0 || epoch <= 0 { return error(mcp_switch_issue) }
	raw := mcp_file_object(text)!
	if policy && (raw.keys().any(it !in ['value', 'lock']) || 'lock' !in raw || model.field(raw, 'value') !is map[string]json2.Any) {
		return error(mcp_switch_issue)
	}
	values := if policy { model.field(raw, 'value').as_map() } else { raw }
	if values.keys().any(it !in ['machineFile', 'projectFile']) || (!policy && values.len == 0) {
		return error(mcp_switch_issue)
	}
	mut db := storage.private_sqlite_writer(p.root, mcp_switch_db)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; BEGIN IMMEDIATE;')!
	old := p.row(db, grant)!
	locked := if policy { next_switch(raw, 'lock', old.locked)! } else { old.locked }
	machine := next_switch(values, 'machineFile', old.machine_file)!
	project := next_switch(values, 'projectFile', old.project_file)!
	action := contracts.mcp_file_write(epoch == p.right(right) && grant == p.right('read'), old.revision == revision,
		policy, old.locked, locked, machine != old.machine_file || project != old.project_file)
	if action == 0 { return error(mcp_switch_issue) }
	if action == 1 { return old }
	next := McpFileSettings{rand.uuid_v4(), machine, project, locked, grant}
	change := db.prepare('UPDATE file_switches SET revision=?,machine=?,project=?,locked=?,checksum=? WHERE product=? AND revision=?')!
	defer { change.close() }
	change.insert_one([next.revision, int(machine).str(), int(project).str(), int(locked).str(),
		next.sum(p.product), p.product, revision], mcp_switch_issue)!
	if p.row(db, grant)! != next || epoch != p.right(right) || grant != p.right('read') {
		return error(mcp_switch_issue)
	}
	db.commit()!
	p.changed('')
	return next
}

pub fn (p McpFilePolicy) edit(revision string, patch string) !McpFileSettings {
	return p.update(revision, patch, false) or { return error(mcp_switch_issue) }
}

// A trusted administrator supplies the resolved kind's value and lock,
// for example {"value":{"machineFile":false},"lock":true}.
pub fn (p McpFilePolicy) apply(revision string, policy string) !McpFileSettings {
	return p.update(revision, policy, true) or { return error(mcp_switch_issue) }
}

pub fn (p McpFilePolicy) workspace_bound() bool {
	return p.view != none
}
