module roomreviews

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.sqlite

struct Delivery {
	request string
	message string
	ticket  Ticket
}

fn delivered(db &sqlite.Connection, owner string, request string) !bool {
	return read_rows(db, 'SELECT 1 FROM receipts WHERE owner=? AND request=?', [owner, request], 1)!.len == 1
}

// First commit an immutable projection. The queue and document are
// independent stores. If either process stops before acknowledgement,
// retrying must use the same id AND identical bytes even after edits.
fn (w Editor) prepare(request string) !Delivery {
	if !model.valid_uuid(request) { return error(refused) }
	mut db, t := w.begin('send')!
	defer { db.close() }
	s := w.scope
	b := batch(db, s.principal)!
	done := delivered(db, s.principal, request)!
	count := number(read_rows(db, 'SELECT count(*) FROM notes WHERE owner=?', [s.principal], 1)![0][0])!
	route := contracts.review_route(w.current(t), done, b.request == request, b.frozen != '', count)
	if route == 0 { return error(refused) }
	mut message := ''
	if route == 3 {
		p := page(db)!
		notes := w.quoted(db, p)!
		// Pseudonymous sender. Never place the principal, private storage
		// path, grants, original offsets or deleted words into model input.
		author := model.sha(w.key + '/' + s.principal)[7..]
		message = '<sender kind="person" id="' + author + '"/>\n' + roomfs.comments_text(s.document, p.name, notes)
		// Use the existing private turn admission limit. Reject before
		// freezing so the person can shorten or clear an oversized review.
		if model.encode(message).len > 1024 || !safe(message) { return error(refused) }
		change(db, 'UPDATE drafts SET frozen=? WHERE owner=? AND request=?', [message, s.principal,
			request])!
	} else if route == 2 {
		message = b.frozen
		if !safe(message) || model.encode(message).len > 1024 { return error(refused) }
	}
	w.finish(db, t)!
	return Delivery{request, message, t}
}

fn (w Editor) enqueue(d Delivery, turns durable.TurnSession) ! {
	s := w.scope
	turns.submit_review(s.root, s.product, s.session, s.document + ':' + d.request, d.message,
		fn [w, d] () bool { return w.current(d.ticket) }) or { return error(refused) }
}

fn (w Editor) acknowledge(d Delivery) ! {
	mut db, t := w.begin('send')!
	defer { db.close() }
	owner := w.scope.principal
	if !delivered(db, owner, d.request)! {
		b := batch(db, owner)!
		if b.request != d.request || b.frozen != d.message { return error(refused) }
		change(db, 'INSERT INTO receipts VALUES(?,?)', [owner, d.request])!
		clear(db, owner, d.request)!
	}
	if !w.current(d.ticket) { return error(refused) }
	w.finish(db, t)!
}

pub fn (w Editor) send(request string, turns durable.TurnSession) ! {
	if !turns.review_target(w.scope.root, w.scope.product, w.scope.session) {
		return error(refused)
	}
	d := w.prepare(request)!
	if d.message == '' { return }
	w.enqueue(d, turns)!
	w.acknowledge(d)!
}
