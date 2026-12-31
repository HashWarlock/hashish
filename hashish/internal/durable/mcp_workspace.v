module durable

// Pi MCP Files kind and override placement (MIT, docs/vroom/PI-LICENSE).
// Only the authenticated host supplies the ancestry and the role lookup.
// Path order is the active room first, then each parent up to the product.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.sqlite
import hashish.internal.storage
import json2
import rand

pub struct McpWorkspaceAccess {
pub:
	role       string
	generation i64
}

@[noinit]
pub struct McpFileWorkspace {
	base   McpFilePolicy
	actor  string
	path   []string
	ticket McpWorkspaceAccess
	key    string
	access fn (string, string, string, string, string) McpWorkspaceAccess @[required]
}

pub struct McpFilePanel {
pub:
	files        string
	workspace    string
	revision     string
	machine_file bool
	project_file bool
	locked       bool
	inherited    bool
	can_make     bool
	can_edit     bool
	can_sign_in  bool
}

const mcp_role_order = ['none', 'viewer', 'participant', 'editor', 'admin']

fn (a McpWorkspaceAccess) admits(actor string, task string, locked bool) bool {
	return a.generation > 0 && contracts.mcp_workspace_allowed(mcp_role_order.index(a.role),
		actor == 'person', actor == 'agent', task != 'read', task == 'credential', locked)
}

// access(principal, product, actor, workspace, operation). A nonpositive
// generation denies. Change the active room's read generation whenever
// the authenticated identity, ancestry or delegated authority changes.
pub fn open_mcp_workspace(p McpFilePolicy, actor string, path []string, access fn (string, string, string, string, string) McpWorkspaceAccess) !McpFileWorkspace {
	if p.view != none || actor !in ['person', 'agent'] || path.len !in 1 .. 33 { return error(mcp_switch_issue) }
	for i, at in path {
		if !model.valid_uuid(at) || at in path[..i] { return error(mcp_switch_issue) }
	}
	ticket := access(p.principal, p.product, actor, path[0], 'read')
	if !ticket.admits(actor, 'read', false) { return error(mcp_switch_issue) }
	w := McpFileWorkspace{p, actor, path.clone(), ticket, rand.uuid_v4(), access}
	w.migrate() or { return error(mcp_switch_issue) }
	w.panel()!
	return w
}

fn (w McpFileWorkspace) right(at string, task string) McpWorkspaceAccess {
	return w.access(w.base.principal, w.base.product, w.actor, at, task)
}

fn (w McpFileWorkspace) held() bool {
	return w.ticket == w.right(w.path[0], 'read')
}

// Migrate existing product stores once. A missing table in a migrated
// store is damage, not permission to bring the machine default back.
fn (w McpFileWorkspace) migrate() ! {
	old := w.base.read()!
	mut db := storage.private_sqlite_writer(w.base.root, mcp_switch_db)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; BEGIN IMMEDIATE;')!
	version := db.query('PRAGMA user_version', [])!
	if version == [['0']] {
		db.exec('CREATE TABLE file_workspaces (
			product TEXT NOT NULL, place TEXT NOT NULL, files TEXT NOT NULL UNIQUE,
			revision TEXT NOT NULL, machine INTEGER NOT NULL, project INTEGER NOT NULL,
			checksum TEXT NOT NULL, PRIMARY KEY(product,place)) WITHOUT ROWID;
			PRAGMA user_version=1;')!
	} else if version != [['1']] { return error(mcp_switch_issue) }
	if !w.held() || old.grant != w.base.right('read') { return error(mcp_switch_issue) }
	db.commit()!
}

struct McpPlaced {
	at       string
	id       string
	revision string
	machine  bool
	project  bool
}

fn (r McpPlaced) checksum(product string) string {
	return model.sha([product, r.at, r.id, r.revision, r.machine.str(), r.project.str()].join('\x00'))
}

fn (w McpFileWorkspace) locate(db &sqlite.Connection, root McpFileSettings, start int, files string) !McpPlaced {
	if !root.locked {
		for at in w.path[start..] {
			rows := db.query_limited('SELECT files,revision,machine,project,checksum,typeof(machine),typeof(project)
				FROM file_workspaces WHERE product=? AND place=? LIMIT 2', [w.base.product, at], 2, 512)!
			if rows.len == 0 { continue }
			r := rows[0]
			if rows.len != 1 || r.len != 7 || !model.valid_uuid(r[0]) || !model.valid_uuid(r[1])
				|| r[2] !in ['0', '1'] || r[3] !in ['0', '1'] || r[5] != 'integer' || r[6] != 'integer' {
				return error(mcp_switch_issue)
			}
			item := McpPlaced{at, r[0], r[1], r[2] == '1', r[3] == '1'}
			if item.checksum(w.base.product) != r[4] { return error(mcp_switch_issue) }
			if files == '' || item.id == files { return item }
		}
	}
	if files != '' { return error(mcp_switch_issue) }
	// No local setting. The root is managed only through product policy.
	return McpPlaced{'', '', root.revision, root.machine_file, root.project_file}
}

struct McpResolution {
	root   McpFileSettings
	item   McpPlaced
	place  string
	source McpWorkspaceAccess
	target McpWorkspaceAccess
	stamp  string
}

fn (w McpFileWorkspace) resolve(db &sqlite.Connection, start int, files string) !McpResolution {
	epoch := w.base.right('read')
	if epoch <= 0 || !w.held() { return error(mcp_switch_issue) }
	root := w.base.row(db, epoch)!
	at := w.path[start]
	target := w.right(at, 'read')
	if !target.admits(w.actor, 'read', false) { return error(mcp_switch_issue) }
	item := w.locate(db, root, start, files)!
	origin := if item.at == '' { at } else { item.at }
	source := w.right(origin, 'read')
	if !source.admits(w.actor, 'read', false) { return error(mcp_switch_issue) }
	stamp := model.sha([root.revision, epoch.str(), w.ticket.generation.str(), at,
		target.generation.str(), source.generation.str(), item.id, item.revision].join('\x00'))
	return McpResolution{root, item, at, source, target, stamp}
}

fn (w McpFileWorkspace) valid(r McpResolution) bool {
	origin := if r.item.at == '' { r.place } else { r.item.at }
	now := w.right(origin, 'read')
	return contracts.mcp_workspace_grant(r.source.generation, now.generation,
		r.root.grant, w.base.right('read'), now.role == r.source.role)
		&& r.target == w.right(r.place, 'read') && w.held()
}

fn (w McpFileWorkspace) inspect(files string) !McpFilePanel {
	mut db := storage.private_sqlite_reader(w.base.root, mcp_switch_db)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; BEGIN;')!
	r := w.resolve(db, 0, files)!
	item := r.item
	higher := item.at != r.place
	locked := r.root.locked
	make := higher && w.right(r.place, 'make').admits(w.actor, 'make', locked)
	edit := item.at != '' && w.right(item.at, 'configure').admits(w.actor, 'configure', locked)
	at := if item.at == '' { r.place } else { item.at }
	sign := w.right(at, 'credential').admits(w.actor, 'credential', locked)
	if !w.valid(r) { return error(mcp_switch_issue) }
	return McpFilePanel{item.id, item.at, r.stamp, item.machine, item.project,
		locked, higher, make, edit, sign}
}

pub fn (w McpFileWorkspace) panel() !McpFilePanel {
	return w.inspect('') or { return error(mcp_switch_issue) }
}

// Workers see the effective switches but never receive a write-capable
// policy handle. The listener follows only changes along this ancestry.
pub fn (w McpFileWorkspace) effective() McpFilePolicy {
	return McpFilePolicy{
		...w.base
		path: w.path.clone()
		view: fn [w] () !McpFileSettings {
			row := w.panel()!
			return McpFileSettings{row.revision, row.machine_file, row.project_file, row.locked, w.ticket.generation}
		}
	}
}

fn (w McpFileWorkspace) write(start int, make bool, files string, expected string, data map[string]json2.Any, current fn () bool) !string {
	if data.keys().any(it !in ['machineFile', 'projectFile']) { return error(mcp_switch_issue) }
	mut db := storage.private_sqlite_writer(w.base.root, mcp_switch_db)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; BEGIN IMMEDIATE;')!
	r := w.resolve(db, start, files)!
	old := r.item
	at := if make { r.place } else { old.at }
	if at == '' { return error(mcp_switch_issue) }
	task := if make { 'make' } else { 'configure' }
	authority := w.right(at, task)
	machine := next_switch(data, 'machineFile', old.machine)!
	project := next_switch(data, 'projectFile', old.project)!
	op := contracts.mcp_workspace_change(make, old.at == at, r.root.locked, old.id == files,
		expected == '' || expected == r.stamp, authority.admits(w.actor, task, r.root.locked),
		old.machine != machine || old.project != project)
	if op == 0 { return error(mcp_switch_issue) }
	if op == 1 {
		if !current() || !w.valid(r) || authority != w.right(at, task) { return error(mcp_switch_issue) }
		return old.id
	}
	id := if make { rand.uuid_v4() } else { old.id }
	next := McpPlaced{at, id, rand.uuid_v4(), machine, project}
	mut args := [next.revision, int(machine).str(), int(project).str(), next.checksum(w.base.product),
		w.base.product, at, id]
	if make {
		stmt := db.prepare('INSERT INTO file_workspaces(revision,machine,project,checksum,product,place,files)
			VALUES(?,?,?,?,?,?,?)')!
		defer { stmt.close() }
		stmt.insert_one(args, mcp_switch_issue)!
	} else {
		stmt := db.prepare('UPDATE file_workspaces SET revision=?,machine=?,project=?,checksum=?
			WHERE product=? AND place=? AND files=? AND revision=?')!
		defer { stmt.close() }
		args << old.revision
		stmt.insert_one(args, mcp_switch_issue)!
	}
	if w.locate(db, r.root, start, id)! != next || !current() || authority != w.right(at, task) || !w.valid(r) {
		return error(mcp_switch_issue)
	}
	db.commit()!
	w.base.changed(at)
	return id
}

// A human save always compares the displayed revision. A blank files
// ID makes an override in this room, including from an inherited value.
pub fn (w McpFileWorkspace) save(expected string, files string, patch string) !string {
	return w.save_if(expected, files, patch, fn () bool { return true })!
}

// Used by the signed page adapter. Recheck its live grant immediately
// before committing, after the row and revision have been compared.
pub fn (w McpFileWorkspace) save_if(expected string, files string, patch string, current fn () bool) !string {
	if !current() || w.actor != 'person' || !model.valid_digest(expected) || patch.len > 4096
		|| (files != '' && !model.valid_uuid(files)) { return error(mcp_switch_issue) }
	return w.write(0, files == '', files, expected, mcp_file_object(patch)!, current) or {
		return error(mcp_switch_issue)
	}
}

// Private adapter data. A credential is specific to this installation,
// the signed-in principal and the effective MCP files record. It is not
// part of the panel, worker reports, or tool output.
pub struct McpAccountScope {
pub:
	directory string
	principal string
	product   string
	room      string
	files     string
	revision  string
	edit      i64
}

pub fn (w McpFileWorkspace) account_scope() !McpAccountScope {
	row := w.panel()!
	at := if row.workspace == '' { w.path[0] } else { row.workspace }
	cap := w.right(at, 'credential')
	editor := row.can_sign_in && cap.admits(w.actor, 'credential', row.locked)
	return McpAccountScope{w.base.root, w.base.principal, w.base.product, w.path[0], row.files,
		row.revision, if editor { cap.generation } else { i64(0) }}
}

pub fn (w McpFileWorkspace) same_handle(other McpFileWorkspace) bool {
	return w.key == other.key
}

pub fn (w McpFileWorkspace) editor_epoch(create bool) i64 {
	if w.actor != 'person' || !w.held() { return 0 }
	task := if create { 'make' } else { 'configure' }
	cap := w.right(w.path[0], task)
	if !cap.admits(w.actor, task, false) { return 0 }
	return cap.generation
}
