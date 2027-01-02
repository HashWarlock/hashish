module roomgitcomments

// Session review behavior adapted from Pi VCS (MIT, docs/vroom/PI-LICENSE).
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomgit
import hashish.internal.sqlite
import json2
import rand
import time

pub struct Author {
pub:
	kind string
	id   string
}

pub struct Comment {
pub:
	comment     string
	parent      string
	anchor      Anchor
	body        string
	author      Author
	author_name string
	at          i64
	state       string
}

pub fn (c Comment) marker() roomgit.ReviewComment {
	return roomgit.ReviewComment{c.comment, c.parent, c.anchor.side, c.anchor.end_line, c.anchor.quote}
}

fn (c Comment) thread() string {
	return if c.parent == '' { c.comment } else { c.parent }
}

fn (c Comment) note() roomgit.SentComment {
	a := c.anchor
	return roomgit.SentComment{c.comment, a.path, a.side, a.line, a.end_line, a.quote,
		c.body, c.parent != ''}
}

const columns = 'SELECT id,parent,anchor,body,owner,kind,name,at_ms,state,pending FROM comments'

fn (s Session) decode(row []string) !Comment {
	anchor := json2.decode[Anchor](row[2], strict: true) or { return error(refused) }
	if !model.valid_uuid(row[0]) || (row[1] != '' && !model.valid_uuid(row[1]))
		|| !s.valid(anchor) || row[3] == '' || !s.text(row[3], 8000)
		|| !model.valid_digest(row[4]) || row[5] !in ['person', 'agent'] || !s.text(row[6], 200)
		|| row[7].i64() <= 0 || row[7].i64().str() != row[7] || row[8] !in ['draft', 'open', 'resolved']
		|| (row[8] == 'draft' && row[5] != 'person')
		|| (row[9] != '' && (row[8] != 'draft' || !model.valid_digest(row[9]))) {
		return error(refused)
	}
	return Comment{row[0], row[1], anchor, row[3], Author{row[5], row[4]}, row[6], row[7].i64(), row[8]}
}

fn (s Session) get(db &sqlite.Connection, id string) !(Comment, bool) {
	if !model.valid_uuid(id) { return error(refused) }
	found := rows(db, columns + ' WHERE id=?', [id], 1)!
	if found.len != 1 { return error(refused) }
	return s.decode(found[0])!, found[0][9] != ''
}

pub fn (s Session) list() ![]Comment {
	db := s.begin(false)!
	defer { db.close() }
	mut out := []Comment{}
	for row in rows(db, columns + ' ORDER BY at_ms', [], 3000)! {
		out << s.decode(row)!
	}
	s.commit(db, false)!
	return out
}

fn state(creating bool, person bool, draft bool, resolve bool) string {
	code := contracts.git_comment_state(creating, person, draft, resolve)
	return ['', 'draft', 'open', 'resolved'][code]
}

fn (s Session) add(db &sqlite.Connection, parent string, a Anchor, body string) !string {
	if body == '' || !s.text(body, 8000) { return error(refused) }
	last := rows(db, 'SELECT coalesce(max(at_ms),0) FROM comments', [], 1)![0][0].i64()
	at := contracts.git_comment_clock(time.now().unix_milli(), last)
	if at == 0 { return error(refused) }
	id := rand.uuid_v4()
	one(db, 'INSERT INTO comments(id,parent,anchor,body,owner,kind,name,at_ms,state)
		VALUES(?,?,?,?,?,?,?,?,?)', [id, parent, json2.encode(a), body, s.owner, s.scope.kind,
		s.scope.name, at.str(), state(true, s.scope.kind == 'person', false, false)])!
	capacity(db)!
	s.commit(db, false)!
	return id
}

pub fn (s Session) comment(selection Selection, body string) !string {
	a := s.anchor(selection)!
	db := s.begin(false)!
	defer { db.close() }
	return s.add(db, '', a, body)
}

pub fn (s Session) reply(id string, body string) !string {
	db := s.begin(false)!
	defer { db.close() }
	c, _ := s.get(db, id)!
	return s.add(db, c.thread(), c.anchor, body)
}

fn (s Session) change(id string, removing bool, body string) ! {
	db := s.begin(false)!
	defer { db.close() }
	c, frozen := s.get(db, id)!
	child := removing && c.parent == '' && rows(db,
		"SELECT 1 FROM comments WHERE parent=? AND pending<>'' LIMIT 1", [id], 1)!.len != 0
	if !contracts.git_comment_mutate(c.author.id == s.owner && c.author.kind == s.scope.kind,
		frozen, removing, child) { return error('notYours') }
	if removing {
		many(db, 'DELETE FROM comments WHERE id=? OR parent=?', [id, id])!
	} else {
		if body == '' || !s.text(body, 8000) { return error(refused) }
		one(db, 'UPDATE comments SET body=? WHERE id=?', [body, id])!
		capacity(db)!
	}
	s.commit(db, false)!
}

pub fn (s Session) edit(id string, body string) ! {
	s.change(id, false, body)!
}

pub fn (s Session) remove(id string) ! {
	s.change(id, true, '')!
}

pub fn (s Session) resolve(id string, resolved bool) ! {
	db := s.begin(false)!
	defer { db.close() }
	c, _ := s.get(db, id)!
	start := c.thread()
	for row in rows(db, 'SELECT id,state FROM comments WHERE id=? OR parent=?', [start, start], 3000)! {
		next := state(false, false, row[1] == 'draft', resolved)
		if next != row[1] {
			one(db, 'UPDATE comments SET state=? WHERE id=?', [next, row[0]])!
		}
	}
	s.commit(db, false)!
}

// Host-derived ownership controls affordances. The store checks it again
// inside the write transaction.
pub fn (s Session) mine(c Comment) bool {
	return c.author.kind == s.scope.kind && c.author.id == s.owner
}
