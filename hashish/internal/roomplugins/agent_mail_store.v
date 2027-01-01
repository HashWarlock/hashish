module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage
import os

// Requests and payload digests, never message text. A message row with
// no spender is one reply grant. Its sequence survives a refused reply.
const mail_file = '.hashstack/agent-mail.sqlite'
const mail_sessions = "CREATE TABLE mail_sessions (session TEXT PRIMARY KEY, mode TEXT NOT NULL CHECK(mode IN ('open','replies','removed')), hidden INTEGER NOT NULL CHECK(hidden IN (0,1))) WITHOUT ROWID"
const mail_table = "CREATE TABLE mail (seq INTEGER PRIMARY KEY, request TEXT UNIQUE NOT NULL, sender TEXT NOT NULL, target TEXT NOT NULL, digest TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('message','reply')), outcome TEXT NOT NULL CHECK(outcome IN ('pending','message','reply')), spent TEXT NOT NULL DEFAULT '', CHECK(outcome='pending' OR outcome=kind))"
const mail_index = 'CREATE INDEX mail_pair ON mail(target,sender,outcome,spent,seq)'
const mail_reverse = 'CREATE INDEX mail_sent ON mail(sender)'
const mail_owed_sql = "SELECT DISTINCT sender FROM mail WHERE target=? AND sender>?
		AND outcome='message' AND spent='' ORDER BY sender LIMIT ?"
const mail_grant_sql = "SELECT request FROM mail WHERE target=? AND sender=? AND outcome='message'
		AND spent='' ORDER BY seq LIMIT 1"

interface MailDb {
	query(statement string, args []string) ![][]string
	exec(statement string) !
}

fn mail_schema(db MailDb, write bool) !bool {
	if write {
		db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	} else { db.exec('BEGIN')! }
	version := db.query('PRAGMA user_version',[])!
	app := db.query('PRAGMA application_id',[])!
	schema := db.query("SELECT CASE WHEN sql IN (?,?,?,?) THEN sql ELSE '' END FROM sqlite_master
		WHERE sql IS NOT NULL ORDER BY name LIMIT 5",[mail_sessions,mail_table,mail_index,mail_reverse])!
	if version == [['0']] && app == [['0']] && schema.len == 0 {
		if !write { return false }
		db.exec(mail_sessions + ';' + mail_table + ';' + mail_index + ';' + mail_reverse +
			';PRAGMA application_id=1213419606; PRAGMA user_version=1;')!
		return true
	}
	if version != [['1']] || app != [['1213419606']] ||
		schema != [[mail_table],[mail_index],[mail_reverse],[mail_sessions]] {
		return error(mail_denied)
	}
	return true
}

fn mail_current(db MailDb, sender string, target string, hidden bool) !MailInbox {
	key := model.sha(target)
	rows := db.query('SELECT session,mode,hidden FROM mail_sessions WHERE session IN (?,?)',
		[model.sha(sender),key])!
	mut inbox := mail_inbox('',false,hidden)
	for row in rows {
		if row[1] !in ['open','replies'] || row[2] !in ['0','1'] { return error(mail_denied) }
		if row[0] == key { inbox = mail_inbox(row[1],row[2]=='1',hidden) }
	}
	return inbox
}

fn (m AgentMail) read_inbox(target string, hidden bool) !MailInbox {
	return read_mail_inbox(m.root, m.sender, target, hidden)!
}

fn read_mail_inbox(root string, sender string, target string, hidden bool) !MailInbox {
	path := storage.private_sqlite_path(root,mail_file)!
	if !os.exists(path) { return mail_inbox('',false,hidden) }
	mut db := storage.private_sqlite_reader(root,mail_file)!
	defer { db.close() }
	if !mail_schema(db,false)! { return mail_inbox('',false,hidden) }
	return mail_current(db,sender,target,hidden)!
}

fn write_mail_inbox(root string, session string, mode string, hidden bool, current fn () bool) ! {
	mut db := storage.private_sqlite_writer(root,mail_file)!
	defer { db.close() }
	mail_schema(db,true)!
	mail_current(db,session,session,hidden)!
	stmt := db.prepare('INSERT OR REPLACE INTO mail_sessions(session,mode,hidden) VALUES(?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([model.sha(session), mode, if hidden { '1' } else { '0' }],mail_denied)!
	if !current() { return error(mail_denied) }
	db.commit()!
}

struct Reservation {
	known   bool
	reply   bool
	outcome string
	refusal int
}

// Reserve the oldest grant and insert the pending receipt in one commit.
// Concurrent workers cannot spend the same grant or place the same call.
fn (m AgentMail) reserve(target string, request string, digest string, g MailGrant) !Reservation {
	mut db := storage.private_sqlite_writer(m.root,mail_file)!
	defer { db.close() }
	mail_schema(db,true)!
	inbox := mail_current(db,m.sender,target,g.target_private)!
	known := db.query('SELECT sender,target,digest,outcome FROM mail WHERE request=?',[request])!
	grant := db.query(mail_grant_sql, [m.sender,target])!
	decision := mail_choice('send',m.sender == target,g,inbox,grant.len == 1)
	same := known.len == 1 && known[0][0] == m.sender && known[0][1] == target
		&& known[0][2] == digest && known[0][3] in ['pending','reply','message']
	action := contracts.mail_reserve(g.approved, known.len != 0, same, decision,grant.len == 1)
	if action == 0 {
		if known.len == 0 { return Reservation{refusal: decision} }
		return error(mail_denied)
	}
	if action == 1 { return Reservation{known: true, outcome: known[0][3]} }
	if action == 3 {
		debit := db.prepare("UPDATE mail SET spent=? WHERE request=? AND spent='' AND outcome='message'")!
		defer { debit.close() }
		debit.insert_one([request,grant[0][0]],mail_denied)!
	}
	kind := if action == 3 { 'reply' } else { 'message' }
	add := db.prepare("INSERT INTO mail(request,sender,target,digest,kind,outcome) VALUES(?,?,?,?,?,'pending')")!
	defer { add.close() }
	add.insert_one([request,m.sender,target,digest,kind],mail_denied)!
	db.commit()!
	return Reservation{reply: action == 3}
}

fn (m AgentMail) ready(target string, request string, g MailGrant, reply bool) !bool {
	mut db := storage.private_sqlite_reader(m.root,mail_file)!
	defer { db.close() }
	if !mail_schema(db,false)! { return false }
	inbox := mail_current(db,m.sender,target,g.target_private)!
	decision := mail_choice('send',false,g,inbox,reply)
	if decision != (if reply { 2 } else { 1 }) { return false }
	rows := db.query("SELECT kind FROM mail WHERE request=? AND sender=? AND target=? AND outcome='pending'",
		[request,m.sender,target])!
	if !reply { return rows == [['message']] }
	return rows == [['reply']] && db.query("SELECT 1 FROM mail WHERE target=? AND sender=? AND outcome='message'
		AND spent=? LIMIT 2",[m.sender,target,request])! == [['1']]
}

fn (m AgentMail) finish_mail(request string, reply bool, outcome string) !string {
	mut db := storage.private_sqlite_writer(m.root,mail_file)!
	defer { db.close() }
	mail_schema(db,true)!
	known := db.query('SELECT kind,outcome FROM mail WHERE request=? AND sender=?',[request,m.sender])!
	kind := if reply { 'reply' } else { 'message' }
	action := contracts.mail_receipt(known == [[kind,'pending']],reply,outcome == 'placed',
		outcome == 'refused',known.len == 0)
	match action {
		0 {
			// A permanent removal won the race. Never recreate its row.
			if known.len == 0 && outcome == 'placed' { return kind }
			return 'unknown'
		}
		1 { return 'unknown' }
		2 {
			if reply {
				restore := db.prepare("UPDATE mail SET spent='' WHERE spent=? AND outcome='message' AND target=?")!
				defer { restore.close() }
				restore.insert_one([request,m.sender],mail_denied)!
			}
			drop := db.prepare("DELETE FROM mail WHERE request=? AND outcome='pending'")!
			defer { drop.close() }
			drop.insert_one([request],mail_denied)!
			db.commit()!
			return 'refused'
		}
		else {
			ack := db.prepare("UPDATE mail SET outcome=kind WHERE request=? AND outcome='pending'")!
			defer { ack.close() }
			ack.insert_one([request],mail_denied)!
			db.commit()!
			return kind
		}
	}
}

// Only a session removal handler can retire the session. An archive must
// keep its grants. A digest tombstone prevents a late write recreating it.
pub fn forget_agent_mail(root string, session string) ! {
	if !mail_id(session) || root == '' || os.is_link(root) || !os.is_dir(root) { return error(mail_denied) }
	mut db := storage.private_sqlite_writer(root,mail_file)!
	defer { db.close() }
	mail_schema(db,true)!
	retire := db.prepare("INSERT OR REPLACE INTO mail_sessions(session,mode,hidden) VALUES(?,'removed',0)")!
	defer { retire.close() }
	retire.insert_one([model.sha(session)],mail_denied)!
	clean := db.prepare('DELETE FROM mail WHERE sender=? OR target=?')!
	defer { clean.close() }
	clean.delete_rows([session,session])!
	db.commit()!
}
