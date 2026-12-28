module storage

import encoding.utf8
import hashish.internal.model { valid_digest, valid_principal }
import hashish.internal.sqlite
import os
import time

const grant_database = '.hashstack/owner-grants.sqlite'
const grant_failure = 'Cannot read or save owner grants'
const grant_limit = 128

// Each change appends the resulting sorted set alongside the audit record.
// A primary-key seek finds the current set without replaying the history.
// Revision orders decisions even if the host clock moves backwards.
const grant_table = 'CREATE TABLE owner_grants (' +
	'product TEXT NOT NULL, pin TEXT NOT NULL, principal TEXT NOT NULL, ' +
	'revision INTEGER NOT NULL CHECK(revision BETWEEN 1 AND 2147483647), ' +
	'owner TEXT NOT NULL, changed_ms INTEGER NOT NULL CHECK(changed_ms>0), ' +
	'skill TEXT NOT NULL, granted INTEGER NOT NULL CHECK(granted IN (0,1)), ' +
	'aliases TEXT NOT NULL CHECK(length(CAST(aliases AS BLOB))<=8319), ' +
	'PRIMARY KEY(product,pin,principal,revision)) WITHOUT ROWID'

struct GrantRecord {
	revision int
	owner    string
	changed  i64
	skill    string
	granted  bool
	aliases  []string
}

fn grant_alias(name string) bool {
	return name.len in 1 .. 65 && name[0] >= `a` && name[0] <= `z`
		&& name.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [`_`, `.`, `-`])
}

fn grant_path(root string, database string, product string, pin string, user string) !string {
	if root == '' || root.contains('\x00') || !utf8.validate_str(root) || os.is_link(root)
		|| product.len !in 1 .. 129 || product.starts_with('-') || product.ends_with('-')
		|| product.contains('--') || !product.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it == `-`)
		|| !valid_digest(pin) || !valid_principal(user) {
		return error('Invalid owner grant scope')
	}
	path := private_sqlite_path(root, database)!
	// Reject a public or replaceable grant store before a writer can chmod
	// it. SQLite can also read journal files while recovering a transaction.
	$if !windows {
		for i, file in [root, os.dir(path), path, path + '-wal', path + '-journal', path + '-shm'] {
			st := os.lstat(file) or {
				if os.is_not_exist(err) { continue }
				return err
			}
			mask := if i < 2 { u32(0o022) } else { u32(0o077) }
			if st.uid != u32(os.geteuid()) || st.mode & mask != 0 {
				return error('Unsafe owner grant permissions')
			}
		}
	}
	return path
}

fn grant_initialized(db &sqlite.Connection) !bool {
	version := db.query('PRAGMA user_version', [])!
	app := db.query('PRAGMA application_id', [])!
	schema := db.query("SELECT CASE WHEN type='table' AND name='owner_grants'
		AND sql=? THEN 1 ELSE 0 END FROM sqlite_master LIMIT 2", [grant_table])!
	if version == [['0']] && app == [['0']] && schema.len == 0 { return false }
	if version != [['1']] || app != [['1213419335']] || schema != [['1']] {
		return error(grant_failure)
	}
	return true
}

fn grant_snapshot(db &sqlite.Connection, product string, pin string, user string) !GrantRecord {
	// Bound each value before the adapter copies it. Select the latest
	// revision even when invalid, so corruption cannot undo a revocation.
	rows := db.query("SELECT
		CASE WHEN typeof(revision)='integer' AND revision BETWEEN 1 AND 2147483647 THEN revision ELSE 0 END,
		CASE WHEN typeof(owner)='text' AND length(CAST(owner AS BLOB))=71 THEN owner ELSE '' END,
		CASE WHEN typeof(changed_ms)='integer' THEN changed_ms ELSE 0 END,
		CASE WHEN typeof(skill)='text' AND length(CAST(skill AS BLOB)) BETWEEN 1 AND 64 THEN skill ELSE '' END,
		CASE WHEN typeof(granted)='integer' AND granted IN (0,1) THEN granted ELSE -1 END,
		CASE WHEN typeof(aliases)='text' AND length(CAST(aliases AS BLOB))<=8319 THEN aliases ELSE '!' END
		FROM owner_grants WHERE product=? AND pin=? AND principal=? ORDER BY revision DESC LIMIT 1",
		[product, pin, user])!
	if rows.len == 0 { return GrantRecord{} }
	row := rows[0]
	// A comma is outside the registry's skill alphabet. 128 aliases of 64
	// bytes each plus the separators fit in 8319 bytes.
	aliases := if row[5] == '' { []string{} } else { row[5].split(',') }
	if row[0].int() < 1 || !valid_principal(row[1]) || row[2].i64() <= 0 || !grant_alias(row[3])
		|| row[4] !in ['0', '1'] || aliases.len > grant_limit || (row[3] in aliases) != (row[4] == '1') {
		return error(grant_failure)
	}
	for i, alias in aliases {
		if !grant_alias(alias) || (i > 0 && aliases[i - 1] >= alias) { return error(grant_failure) }
	}
	return GrantRecord{row[0].int(), row[1], row[2].i64(), row[3], row[4] == '1', aliases}
}

// The engine authenticates the principal and verifies the policy digest.
// Multiple approved policies can coexist. Reading another policy never
// migrates or revokes grants, even if it names the same users and skills.
pub fn owner_grants(root string, product string, pin string, user string) ![]string {
	path := grant_path(root, grant_database, product, pin, user)!
	if !os.exists(path) { return []string{} }
	mut db := private_sqlite_reader(root, grant_database)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !grant_initialized(db)! { return []string{} }
	return grant_snapshot(db, product, pin, user)!.aliases
}

// The engine authenticates the owner and checks the requested skill.
// Acquire the writer lock before reading so concurrent updates compose.
pub fn set_owner_grant(root string, product string, pin string, user string, skill string,
	owner string, grant bool) !bool {
	if !grant_alias(skill) || !valid_principal(owner) { return error('Invalid owner grant') }
	path := grant_path(root, grant_database, product, pin, user)!
	if !grant && !os.exists(path) { return false }
	mut db := private_sqlite_writer(root, grant_database)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;
		PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	if !grant_initialized(db)! {
		db.exec(grant_table + '; PRAGMA application_id=1213419335; PRAGMA user_version=1;')!
	}
	current := grant_snapshot(db, product, pin, user)!
	if (skill in current.aliases) == grant { return false }
	if grant && current.aliases.len >= grant_limit { return error('Owner grant limit reached') }
	if current.revision == 2147483647 { return error(grant_failure) }
	mut aliases := current.aliases.filter(it != skill)
	if grant {
		aliases << skill
		aliases.sort()
	}
	next := GrantRecord{current.revision + 1, owner, time.now().unix_milli(), skill, grant, aliases}
	stmt := db.prepare('INSERT INTO owner_grants(product,pin,principal,revision,owner,changed_ms,
		skill,granted,aliases) VALUES(?,?,?,?,?,?,?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([product, pin, user, next.revision.str(), owner, next.changed.str(), skill,
		int(grant).str(), aliases.join(',')], grant_failure)!
	if grant_snapshot(db, product, pin, user)! != next { return error(grant_failure) }
	db.commit()!
	return true
}
