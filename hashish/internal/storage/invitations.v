module storage

import crypto.rand
import hashish.internal.contracts
import hashish.internal.model { valid_principal }
import hashish.internal.sqlite
import os
import time

// A separate store leaves the versioned owner-grant audit log unchanged.
// Acceptance and the role it supplies are the same SQLite row. There is no
// independent grant write to lose, duplicate or accidentally revoke.
const invitation_database = '.hashstack/role-invitations.sqlite'
const invitation_failure = 'Invalid role invitation store'
const invitation_denied = 'Invitation unavailable'
const invitation_table = 'CREATE TABLE invitations (' +
	'product TEXT NOT NULL, pin TEXT NOT NULL, principal TEXT NOT NULL, id TEXT NOT NULL, ' +
	'owner TEXT NOT NULL, agent TEXT NOT NULL, role TEXT NOT NULL, ' +
	'created INTEGER NOT NULL CHECK(created>0), expires INTEGER NOT NULL CHECK(expires>created), ' +
	'accepted INTEGER NOT NULL DEFAULT 0 CHECK(accepted=0 OR (accepted>=created AND accepted<expires)), ' +
	"withdrawn INTEGER NOT NULL DEFAULT 0 CHECK(withdrawn>=0), removed_by TEXT NOT NULL DEFAULT '', " +
	'PRIMARY KEY(product,pin,principal,id)) WITHOUT ROWID'

// IDs are public selectors, never bearer credentials. The engine authenticates
// both parties. Product, approval digest and recipient scope every lookup.
pub struct Invitation {
pub:
	id        string
	recipient string
	owner     string
	agent     string
	role      string
	created   i64
	expires   i64
	accepted  i64
	withdrawn i64
}

fn invitation_initialized(db &sqlite.Connection) !bool {
	version := db.query('PRAGMA user_version', [])!
	app := db.query('PRAGMA application_id', [])!
	schema := db.query("SELECT CASE WHEN type='table' AND name='invitations'
		AND sql=? THEN 1 ELSE 0 END FROM sqlite_master LIMIT 2", [invitation_table])!
	if version == [['0']] && app == [['0']] && schema.len == 0 { return false }
	if version != [['1']] || app != [['1213419337']] || schema != [['1']] {
		return error(invitation_failure)
	}
	return true
}

fn invitation_rows(db &sqlite.Connection, product string, pin string, user string,
	id string, now i64) ![]Invitation {
	mut args := [product, pin, user]
	mut where := ' AND withdrawn=0 AND (accepted>0 OR expires>?) ORDER BY created,id'
	if id == '' {
		args << now.str()
	} else {
		where = ' AND id=?'
		args << id
	}
	rows := db.query_limited('SELECT id,owner,agent,role,created,expires,accepted,withdrawn
		FROM invitations WHERE product=? AND pin=? AND principal=?' + where, args, grant_limit, 65536)!
	mut items := []Invitation{}
	for row in rows {
		item := Invitation{row[0], user, row[1], row[2], row[3], row[4].i64(), row[5].i64(),
			row[6].i64(), row[7].i64()}
		if item.id.len != 32 || !item.id.bytes().all(it.is_hex_digit()) || !valid_principal(item.owner)
			|| item.owner == user || !grant_alias(item.agent) || !grant_alias(item.role)
			|| item.created.str() != row[4] || item.expires.str() != row[5]
			|| item.accepted.str() != row[6] || item.withdrawn.str() != row[7]
			|| item.expires <= 0 || item.expires != contracts.invite_deadline(item.created)
			|| item.withdrawn < 0 || (item.accepted != 0 && (item.accepted < item.created
			|| item.accepted >= item.expires)) {
			return error(invitation_failure)
		}
		items << item
	}
	return items
}

pub fn role_invitations(root string, product string, pin string, user string) ![]Invitation {
	path := grant_path(root, invitation_database, product, pin, user)!
	if !os.exists(path) { return []Invitation{} }
	mut db := private_sqlite_reader(root, invitation_database)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !invitation_initialized(db)! { return []Invitation{} }
	return invitation_rows(db, product, pin, user, '', time.now().unix_milli())!
}

pub fn offer_role(root string, product string, pin string, user string, owner string, agent string,
	role string, authorized bool) !Invitation {
	if !authorized || !valid_principal(owner) || owner == user || !grant_alias(agent) || !grant_alias(role) {
		return error(invitation_denied)
	}
	grant_path(root, invitation_database, product, pin, user)!
	mut db := private_sqlite_writer(root, invitation_database)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;
		PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	if !invitation_initialized(db)! {
		db.exec(invitation_table + '; PRAGMA application_id=1213419337; PRAGMA user_version=1;')!
	}
	now := time.now().unix_milli()
	expires := contracts.invite_deadline(now)
	items := invitation_rows(db, product, pin, user, '', now)!
	if expires == 0 || !contracts.invite_slot(authorized, items.any(it.role == role), items.len) {
		return error('Role already offered or invitation limit reached')
	}
	item := Invitation{rand.bytes(16)!.hex(), user, owner, agent, role, now, expires, 0, 0}
	stmt := db.prepare('INSERT INTO invitations(product,pin,principal,id,owner,agent,role,created,expires)
		VALUES(?,?,?,?,?,?,?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([product, pin, user, item.id, owner, agent, role, now.str(), expires.str()],
		invitation_failure)!
	db.commit()!
	return item
}

// Take the writer lock before the final read and clock sample. A concurrent
// acceptance must not prevent an owner from withdrawing the same source.
pub fn change_invitation(root string, product string, pin string, expected Invitation,
	actor string, direct bool, authorized bool, withdraw bool) !Invitation {
	user := expected.recipient
	path := grant_path(root, invitation_database, product, pin, user)!
	if !os.exists(path) || expected.id.len != 32 || !valid_principal(actor) || !direct {
		return error(invitation_denied)
	}
	mut db := private_sqlite_writer(root, invitation_database)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;
		PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	if !invitation_initialized(db)! { return error(invitation_denied) }
	items := invitation_rows(db, product, pin, user, expected.id, 0)!
	item := items[0] or { return error(invitation_denied) }
	now := time.now().unix_milli()
	mut result := item
	if withdraw {
		same := Invitation{ ...expected, accepted: item.accepted } == item
		if now <= 0 || !contracts.invite_withdraw(authorized, actor != user, same, item.withdrawn != 0) {
			return error(invitation_denied)
		}
		stmt := db.prepare('UPDATE invitations SET withdrawn=?, removed_by=?
			WHERE product=? AND pin=? AND principal=? AND id=? AND withdrawn=0')!
		defer { stmt.close() }
		stmt.insert_one([now.str(), actor, product, pin, user, item.id], invitation_denied)!
		result = Invitation{ ...item, withdrawn: now }
	} else {
		open := contracts.invite_open(item.created, item.expires, now, item.accepted != 0, item.withdrawn != 0)
		if !contracts.invite_redeem(open, actor == user, direct, authorized, item == expected) {
			return error(invitation_denied)
		}
		stmt := db.prepare('UPDATE invitations SET accepted=? WHERE product=? AND pin=?
			AND principal=? AND id=? AND accepted=0 AND withdrawn=0')!
		defer { stmt.close() }
		stmt.insert_one([now.str(), product, pin, user, item.id], invitation_denied)!
		result = Invitation{ ...item, accepted: now }
	}
	db.commit()!
	return result
}
