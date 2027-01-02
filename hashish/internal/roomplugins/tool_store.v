module roomplugins

import hashish.internal.contracts
import hashish.internal.storage
import json2
import os

const tool_database = '.hashstack/agent-tools.sqlite'
const tool_table = 'CREATE TABLE agent_tools (' +
	'scope TEXT PRIMARY KEY NOT NULL CHECK(length(scope)=71), ' +
	'epoch INTEGER NOT NULL CHECK(epoch BETWEEN 1 AND 2147483647), ' +
	'present INTEGER NOT NULL CHECK(present IN (0,1)), ' +
	'disabled TEXT NOT NULL CHECK(length(CAST(disabled AS BLOB)) BETWEEN 2 AND 32768), ' +
	'lines INTEGER NOT NULL CHECK(lines BETWEEN 0 AND 100000), ' +
	'bytes INTEGER NOT NULL CHECK(bytes BETWEEN 0 AND 10485760)) WITHOUT ROWID'

struct ToolRow {
	epoch    int
	settings ToolSettings
	written  bool
}

interface ToolQuery {
	query(statement string, args []string) ![][]string
}

fn tool_schema(db ToolQuery) !bool {
	app := db.query('PRAGMA application_id', [])!
	version := db.query('PRAGMA user_version', [])!
	schema := db.query("SELECT CASE WHEN type='table' AND name='agent_tools'
		AND sql=? THEN 1 ELSE 0 END FROM sqlite_master LIMIT 2", [tool_table])!
	if app == [['0']] && version == [['0']] && schema.len == 0 { return false }
	if app != [['1213419604']] || version != [['1']] || schema != [['1']] {
		return error(tool_denied)
	}
	return true
}

fn (f ToolFamily) stored(db ToolQuery) !ToolRow {
	rows := db.query("SELECT
		CASE WHEN typeof(epoch)='integer' THEN epoch ELSE 0 END,
		CASE WHEN typeof(present)='integer' THEN present ELSE -1 END,
		CASE WHEN typeof(disabled)='text' AND length(CAST(disabled AS BLOB)) BETWEEN 2 AND 32768
			THEN disabled ELSE '' END,
		CASE WHEN typeof(lines)='integer' THEN lines ELSE -1 END,
		CASE WHEN typeof(bytes)='integer' THEN bytes ELSE -1 END
		FROM agent_tools WHERE scope=? LIMIT 2", [f.key])!
	if rows.len == 0 { return ToolRow{ settings: f.defaults() } }
	if rows.len != 1 { return error(tool_denied) }
	r := rows[0]
	epoch := r[0].int()
	// The family is part of the primary key. Context has one integer
	// limit, so use the existing first numeric slot without a migration.
	stored_limit := r[3].int()
	// Subagent settings reserve this otherwise unused slot for the
	// distinction between a seed and an explicit all-on write.
	sub := f.scope.kind == subagent_family
	if sub && (stored_limit !in [0, 1] || (stored_limit == 1 && r[1] != '1')) {
		return error(tool_denied)
	}
	lines := if f.scope.kind == context_family || sub { 0 } else { stored_limit }
	limit := if f.scope.kind == context_family { stored_limit } else { 0 }
	bytes := r[4].int()
	if epoch < 1 || epoch.str() != r[0] || r[1] !in ['0', '1'] || stored_limit.str() != r[3] || !f.valid_search_limit(limit)
		|| bytes.str() != r[4] || !contracts.tool_change_commit(true, false, false, f.coding(), lines, bytes) {
		return error(tool_denied)
	}
	names := json2.decode[[]string](r[2], strict: true)!
	if json2.encode(names) != r[2] { return error(tool_denied) }
	// Older rows may include retired names or duplicates. Never pass an
	// unfamiliar name to a host callback or interpret it as a grant.
	values := ToolSettings{r[1] == '1', f.ordered(names, true)!, lines, bytes, limit}
	if !values.present && values != f.defaults() { return error(tool_denied) }
	if sub && (names != values.disabled || (stored_limit == 0 && names.len != 0)) {
		return error(tool_denied)
	}
	return ToolRow{epoch, values, sub && stored_limit == 1}
}

fn (f ToolFamily) snapshot() !ToolRow {
	return f.load_row() or { return error(tool_denied) }
}

fn (f ToolFamily) load_row() !ToolRow {
	path := storage.private_sqlite_path(f.root, tool_database)!
	if !os.exists(path) { return ToolRow{ settings: f.defaults() } }
	mut db := storage.private_sqlite_reader(f.root, tool_database)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !tool_schema(db)! { return ToolRow{ settings: f.defaults() } }
	return f.stored(db)!
}

fn (f ToolFamily) change(c ToolChange) !ToolSettings {
	if (f.scope.kind in [subagent_family,docs_family] || f.scope.kind in brokered_families) && f.scope.agent && c.origin == none {
		return error(tool_denied)
	}
	f.require(c.op, c.action, c.name, true)!
	return f.write_row(c) or {
		if err.msg() == tool_invalid { return err }
		return error(tool_denied)
	}
}

// A writer acquires the row before deriving a new set. Readback, policy
// and cancellation are checked before commit. Closing on any error rolls
// the transaction back, including a first writer's schema.
fn (f ToolFamily) write_row(c ToolChange) !ToolSettings {
	mut db := storage.private_sqlite_writer(f.root, tool_database)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;
		PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	if !tool_schema(db)! {
		db.exec(tool_table + '; PRAGMA application_id=1213419604; PRAGMA user_version=1;')!
	}
	before := f.stored(db)!
	if expected := c.expected {
		if !contracts.model_panel_epoch(expected, before.epoch, c.op == 2, before.settings.present) {
			return error(tool_denied)
		}
	}
	managed := 'manage' !in before.settings.disabled
	f.require(c.op, c.action, c.name, managed)!
	next := f.updated(before.settings, c)!
	if c.op == 2 && before.epoch == 2147483647 { return error(tool_denied) }
	epoch := before.epoch + int(c.op == 2)
	written := f.scope.kind == subagent_family && next.present &&
		(c.op != 2 || c.explicit || next.disabled.len > 0)
	if next != before.settings || written != before.written {
		stmt := db.prepare('INSERT OR REPLACE INTO agent_tools(scope,epoch,present,disabled,lines,bytes)
			VALUES(?,?,?,?,?,?)')!
		defer { stmt.close() }
		stored_slot := if f.scope.kind == context_family {
			next.search_limit
		} else if f.scope.kind == subagent_family {
			int(written)
		} else {
			next.max_lines
		}
		stmt.insert_one([f.key, epoch.str(), int(next.present).str(), json2.encode(next.disabled),
			stored_slot.str(), next.max_bytes.str()], tool_denied)!
		if f.stored(db)! != ToolRow{epoch, next, written} { return error(tool_denied) }
	}
	allowed, locked := f.access(c.op, c.action, c.name, managed, false)!
	if origin := c.origin {
		if f.scope.kind == docs_family || f.scope.kind in brokered_families {
			origin.group_write(f,c.op,before,db)!
		} else {
			origin.check_sub_write(f, c.op, before, db)!
		}
	} else if f.scope.agent && c.expected != none {
		method := if f.scope.kind == context_family {
			context_prefix + c.action
		} else if f.scope.kind == mail_family {
			mail_prefix + c.action
		} else {
			'pi__model_tools__tools__switch'
		}
		permitted, _ := f.access(5, 'invoke', method, managed, false)!
		if !permitted { return error(tool_denied) }
	}
	changed := before.settings.disabled != next.disabled || (before.settings.present && !next.present)
		|| (f.scope.kind == context_family && before.settings != next)
	if !contracts.tool_change_commit(allowed, locked, changed, f.coding(), next.max_lines, next.max_bytes) {
		return error(tool_denied)
	}
	if current := c.current {
		if !current() { return error(tool_denied) }
	}
	db.commit()!
	return next
}
