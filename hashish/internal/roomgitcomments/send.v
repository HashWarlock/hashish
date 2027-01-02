module roomgitcomments

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import hashish.internal.roomgit
import hashish.internal.sqlite
import json2

struct Delivery {
	key     string
	message string
	count   int
}

fn (s Session) projection(db &sqlite.Connection, pending string) !Delivery {
	found := rows(db, columns + " WHERE owner=? AND kind='person' AND state='draft'
		AND pending=? ORDER BY at_ms", [s.owner, pending], 500)!
	mut notes := []roomgit.SentComment{}
	for item in found {
		notes << s.decode(item)!.note()
	}
	message := '<sender kind="person" id="' + s.owner[7..] + '"/>\n'
		+ roomgit.comments_text(s.folder, notes)!
	if model.encode(message).len > 1024 || !s.scope.repo.clean(message) { return error(refused) }
	return Delivery{pending, message, notes.len}
}

// Commit the exact projection before crossing into the conversation store.
// A later draft must never be acknowledged by an earlier request.
fn (s Session) prepare(request string) !Delivery {
	if request == '' || !s.text(request, 100) { return error(refused) }
	db := s.begin(true)!
	defer { db.close() }
	key := model.sha(json2.encode([s.owner, request]))
	done := rows(db, "SELECT count FROM deliveries WHERE owner=? AND request=? AND message=''",
		[s.owner, key], 1)!
	batch := rows(db, "SELECT request,message,count FROM deliveries WHERE owner=? AND message<>''",
		[s.owner], 1)!
	n := rows(db, "SELECT count(*) FROM comments WHERE owner=? AND state='draft' AND pending=''",
		[s.owner], 1)![0][0].int()
	route := contracts.git_comment_send(s.current(true), done.len == 1, batch.len == 1,
		batch.len == 1 && batch[0][0] == key, n)
	if route == 0 {
		if n == 0 && batch.len == 0 && s.current(true) { return error('nothingToSend') }
		return error(refused)
	}
	if route == 1 {
		s.commit(db, true)!
		return Delivery{key, '', done[0][0].int()}
	}
	projected := s.projection(db, if route == 2 { key } else { '' })!
	if route == 2 {
		if projected.message != batch[0][1] || projected.count.str() != batch[0][2] {
			return error(refused)
		}
	} else {
		if n != projected.count { return error(refused) }
		one(db, 'INSERT INTO deliveries VALUES(?,?,?,?)', [s.owner, key, projected.message, n.str()])!
		many(db, "UPDATE comments SET pending=? WHERE owner=? AND state='draft' AND pending=''",
			[key, s.owner])!
	}
	s.commit(db, true)!
	return Delivery{key, projected.message, projected.count}
}

fn (s Session) enqueue(d Delivery, turns durable.TurnSession) ! {
	scope := s.scope
	turns.submit_review(scope.root, scope.product, scope.session, 'git:' + d.key[7..], d.message,
		fn [s] () bool { return s.current(true) }) or { return error(refused) }
}

fn (s Session) acknowledge(d Delivery) ! {
	db := s.begin(true)!
	defer { db.close() }
	batch := rows(db, 'SELECT message,count FROM deliveries WHERE owner=? AND request=?',
		[s.owner, d.key], 1)!
	if batch.len != 1 || batch[0][1] != d.count.str() { return error(refused) }
	if batch[0][0] != '' {
		if d.message != batch[0][0] || s.projection(db, d.key)! != d { return error(refused) }
		many(db, "UPDATE comments SET state='open', pending='' WHERE owner=? AND pending=? AND state='draft'",
			[s.owner, d.key])!
		one(db, "UPDATE deliveries SET message='' WHERE owner=? AND request=?", [s.owner, d.key])!
	}
	s.commit(db, true)!
}

pub fn (s Session) send(request string, turns durable.TurnSession) !int {
	if !turns.review_target(s.scope.root, s.scope.product, s.scope.session) { return error(refused) }
	d := s.prepare(request)!
	if d.message != '' {
		s.enqueue(d, turns)!
		s.acknowledge(d)!
	}
	return d.count
}
