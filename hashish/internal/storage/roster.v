module storage

import hashish.internal.contracts
import hashish.internal.model { digest, strings_any, valid_digest, valid_principal }
import hashish.internal.sqlite
import os
import rand
import time

const roster_path = '.hashstack/radius-roster.sqlite'
const roster_error = 'Invalid Radius directory store'
const roster_denied = 'Radius group operation unavailable'
const stale_refresh = 'Radius refresh superseded'

// No raw subjects, tokens, organization IDs, grantable agent claims or
// session material. Scope binds a product and approval. Source binds the
// issuer and organization. Membership is indexed by principal for each call.
const roster_tables = [
	'CREATE TABLE connections (scope TEXT, source TEXT, generation TEXT NOT NULL,
		checked INTEGER NOT NULL, pending INTEGER NOT NULL CHECK(pending IN (0,1)),
		PRIMARY KEY(scope,source)) WITHOUT ROWID',
	'CREATE TABLE people (scope TEXT, source TEXT, person TEXT, name TEXT NOT NULL,
		PRIMARY KEY(scope,source,person)) WITHOUT ROWID',
	'CREATE TABLE groups_list (scope TEXT, source TEXT, team TEXT, name TEXT NOT NULL,
		PRIMARY KEY(scope,source,team)) WITHOUT ROWID',
	'CREATE TABLE memberships (scope TEXT, person TEXT, source TEXT, team TEXT,
		PRIMARY KEY(scope,person,source,team)) WITHOUT ROWID',
	'CREATE TABLE assignments (scope TEXT, source TEXT, team TEXT, role TEXT,
		owner TEXT NOT NULL, agent TEXT NOT NULL, PRIMARY KEY(scope,source,team,role)) WITHOUT ROWID',
]

pub struct RosterKey {
pub:
	product string
	pin     string
	source  string
	owner   string
}

pub struct RosterPerson {
pub:
	user string
	name string
}

pub struct RosterGroup {
pub:
	id      string
	name    string
	members []string
}

pub struct RosterGrant {
pub:
	group string
	role  string
	owner string
	agent string
}

pub struct RosterSummary {
pub:
	checked i64
	active  bool
	people  []RosterPerson
	groups  []RosterGroup
	grants  []RosterGrant
}

fn roster_scope(product string, pin string) string {
	return digest(strings_any([product, pin]))
}

fn (key RosterKey) args() []string {
	return [roster_scope(key.product, key.pin), key.source]
}

fn (key RosterKey) path(root string) !string {
	if !valid_digest(key.source) { return error(roster_error) }
	return grant_path(root, roster_path, key.product, key.pin, key.owner)!
}

fn roster_schema(db &sqlite.Connection, create bool) !bool {
	version := db.query('PRAGMA user_version', [])!
	app := db.query('PRAGMA application_id', [])!
	rows := db.query_limited('SELECT sql FROM sqlite_master', [], roster_tables.len, 8192)!
	if version == [['0']] && app == [['0']] && rows.len == 0 {
		if !create { return false }
		db.exec(roster_tables.join(';') + '; PRAGMA application_id=1213419346; PRAGMA user_version=1;')!
		return true
	}
	if version != [['1']] || app != [['1213419346']] || rows.len != roster_tables.len {
		return error(roster_error)
	}
	for sql in roster_tables {
		if [sql] !in rows { return error(roster_error) }
	}
	return true
}

fn (key RosterKey) writer(root string) !&sqlite.Connection {
	key.path(root)!
	mut db := private_sqlite_writer(root, roster_path)!
	mut ready := false
	defer { if !ready { db.close() } }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;
		PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	roster_schema(db, true)!
	ready = true
	return db
}

fn roster_one(db &sqlite.Connection, query string, args []string) ! {
	stmt := db.prepare(query)!
	defer { stmt.close() }
	stmt.insert_one(args, roster_error)!
}

fn roster_clear(db &sqlite.Connection, query string, args []string) ! {
	stmt := db.prepare(query)!
	defer { stmt.close() }
	stmt.delete_rows(args)!
}

fn (key RosterKey) connection(db &sqlite.Connection) !(string, i64, bool) {
	rows := db.query('SELECT generation,checked,pending FROM connections WHERE scope=? AND source=?',
		key.args())!
	if rows.len == 0 { return '', 0, false }
	row := rows[0]
	stamp := row[1].i64()
	if row[0].len != 36 || stamp.str() != row[1] || stamp < 0 || row[2] !in ['0','1'] {
		return error(roster_error)
	}
	return row[0], stamp, row[2] == '1'
}

// Hold the writer only to reserve a generation. A later sync or disconnect
// fences delayed reads and also stops an older foreground watcher.
pub fn (key RosterKey) begin_refresh(root string, expected string, disconnect bool) !string {
	mut db := key.writer(root)!
	defer { db.close() }
	previous, checked, pending := key.connection(db)!
	if expected != '' && (previous != expected || pending) { return error(stale_refresh) }
	stamp := if disconnect { i64(0) } else { checked }
	generation := rand.uuid_v4()
	mut args := key.args()
	args << [generation, stamp.str(), if disconnect { '0' } else { '1' }]
	roster_one(db, 'INSERT OR REPLACE INTO connections VALUES(?,?,?,?,?)', args)!
	db.commit()!
	return generation
}

fn (key RosterKey) assignments(db &sqlite.Connection) ![]RosterGrant {
	rows := db.query_limited('SELECT team,role,owner,agent FROM assignments
		WHERE scope=? AND source=? ORDER BY team,role', key.args(), grant_limit, 65536)!
	mut grants := []RosterGrant{}
	for row in rows {
		if !valid_digest(row[0]) || !grant_alias(row[1]) || !valid_principal(row[2]) || !grant_alias(row[3]) {
			return error(roster_error)
		}
		grants << RosterGrant{row[0],row[1],row[2],row[3]}
	}
	return grants
}

fn (key RosterKey) drop_role(db &sqlite.Connection, team string, role string) ! {
	mut args := key.args()
	args << [team,role]
	roster_clear(db, 'DELETE FROM assignments WHERE scope=? AND source=? AND team=? AND role=?', args)!
}

fn (key RosterKey) replace_rows(db &sqlite.Connection, people []RosterPerson,
	groups []RosterGroup, confirmed bool) ! {
	args := key.args()
	if !contracts.roster_limits(people.len, groups.len, 0) { return error(roster_error) }
	roster_clear(db, 'DELETE FROM people WHERE scope=? AND source=?', args)!
	person := db.prepare('INSERT INTO people VALUES(?,?,?,?)')!
	defer { person.close() }
	mut users := map[string]bool{}
	for item in people {
		if !valid_principal(item.user) || item.user == key.owner || item.name == '' {
			return error(roster_error)
		}
		person.insert_one([args[0],args[1],item.user,item.name], roster_error)!
		users[item.user] = true
	}
	if !confirmed { return }
	roster_clear(db, 'DELETE FROM groups_list WHERE scope=? AND source=?', args)!
	roster_clear(db, 'DELETE FROM memberships WHERE scope=? AND source=?', args)!
	team := db.prepare('INSERT INTO groups_list VALUES(?,?,?,?)')!
	defer { team.close() }
	link := db.prepare('INSERT INTO memberships VALUES(?,?,?,?)')!
	defer { link.close() }
	mut present := map[string]bool{}
	mut count := 0
	for group in groups {
		if !valid_digest(group.id) || group.name == '' { return error(roster_error) }
		team.insert_one([args[0],args[1],group.id,group.name], roster_error)!
		present[group.id] = true
		for member in group.members {
			count++
			if member !in users || !contracts.roster_limits(people.len, groups.len, count) {
				return error(roster_error)
			}
			link.insert_one([args[0],member,args[1],group.id], roster_error)!
		}
	}
	for grant in key.assignments(db)! {
		if !contracts.roster_keep_grant(confirmed, grant.group in present) {
			key.drop_role(db, grant.group, grant.role)!
		}
	}
}

// A successful write consumes its generation once. A malformed membership
// can update independently verified people but never authorize or prune.
pub fn (key RosterKey) finish_refresh(root string, generation string, approved bool, people_ok bool,
	memberships_ok bool, groups_ok bool, people []RosterPerson, groups []RosterGroup) !int {
	mut db := key.writer(root)!
	defer { db.close() }
	current, _, pending := key.connection(db)!
	stage := contracts.roster_apply(pending && generation == current, approved, people_ok,
		memberships_ok, groups_ok)
	if stage < 0 { return error(stale_refresh) }
	if stage > 0 { key.replace_rows(db, people, groups, stage == 2)! }
	now := if stage == 2 { time.now().unix_milli() } else { i64(0) }
	if stage == 2 && contracts.roster_deadline(now) == 0 { return error(roster_error) }
	args := key.args()
	roster_one(db, 'UPDATE connections SET checked=?,pending=0
		WHERE scope=? AND source=? AND generation=? AND pending=1',
		[now.str(),args[0],args[1],generation])!
	db.commit()!
	return stage
}

pub fn (key RosterKey) set_role(root string, team string, role string, agent string, remove bool,
	approved bool, held bool) !bool {
	if !valid_digest(team) || !grant_alias(role) || !grant_alias(agent) { return error(roster_denied) }
	mut db := key.writer(root)!
	defer { db.close() }
	_, checked, _ := key.connection(db)!
	grants := key.assignments(db)!
	exists := grants.any(it.group == team && it.role == role)
	mut args := key.args()
	args << team
	known := db.query('SELECT 1 FROM groups_list WHERE scope=? AND source=? AND team=?', args)!.len == 1
	change := contracts.roster_assign(remove, approved, contracts.roster_fresh(checked, time.now().unix_milli()),
		known, held, exists, grants.len)
	match change {
		0 {}
		1 {
			args << [role,key.owner,agent]
			roster_one(db, 'INSERT INTO assignments VALUES(?,?,?,?,?,?)', args)!
		}
		2 { key.drop_role(db, team, role)! }
		else { return error(roster_denied) }
	}
	db.commit()!
	return change != 0
}

pub fn (key RosterKey) directory(root string) !RosterSummary {
	if !os.exists(key.path(root)!) { return RosterSummary{} }
	mut db := private_sqlite_reader(root, roster_path)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !roster_schema(db, false)! { return RosterSummary{} }
	_, checked, _ := key.connection(db)!
	people := db.query_limited('SELECT person,name FROM people WHERE scope=? AND source=? ORDER BY person',
		key.args(), 2048, 2097152)!
	active := contracts.roster_fresh(checked, time.now().unix_milli())
	mut groups := []RosterGroup{}
	if active {
		mut links := map[string][]string{}
		for row in db.query_limited('SELECT team,person FROM memberships WHERE scope=? AND source=?
			ORDER BY person', key.args(), 8192, 2097152)! {
			links[row[0]] << row[1]
		}
		for row in db.query_limited('SELECT team,name FROM groups_list WHERE scope=? AND source=?
			ORDER BY team', key.args(), 1024, 1048576)! {
			groups << RosterGroup{row[0],row[1],links[row[0]]}
		}
	}
	return RosterSummary{checked, active, people.map(RosterPerson{it[0], it[1]}), groups,
		key.assignments(db)!}
}

// All three tables must agree inside one snapshot. Product and issuer
// digests bind the join. The engine separately checks the owner and agent.
pub struct Membership {
pub:
	grant RosterGrant
	user string
	checked i64
}

pub fn roster_roles(root string, product string, pin string, user string) ![]Membership {
	path := grant_path(root, roster_path, product, pin, user)!
	if !os.exists(path) { return []Membership{} }
	mut db := private_sqlite_reader(root, roster_path)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !roster_schema(db, false)! { return []Membership{} }
	rows := db.query_limited('SELECT a.team,a.role,a.owner,a.agent,c.checked,m.person FROM memberships m
		JOIN assignments a ON a.scope=m.scope AND a.source=m.source AND a.team=m.team
		JOIN connections c ON c.scope=m.scope AND c.source=m.source
		JOIN people p ON p.scope=m.scope AND p.source=m.source AND p.person=m.person
		JOIN groups_list g ON g.scope=m.scope AND g.source=m.source AND g.team=m.team
		WHERE m.scope=? AND m.person=? AND c.checked>0 ORDER BY a.role,a.team',
		[roster_scope(product,pin),user], 4096, 2097152)!
	mut grants := []Membership{}
	for row in rows {
		if !valid_digest(row[0]) || !grant_alias(row[1]) || !valid_principal(row[2])
			|| !grant_alias(row[3]) || row[4].i64().str() != row[4] { return error(roster_error) }
		grants << Membership{RosterGrant{row[0],row[1],row[2],row[3]},row[5],row[4].i64()}
	}
	return grants
}
