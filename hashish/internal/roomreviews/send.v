module roomreviews

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import hashish.internal.sqlite
import json2

struct Delivery {
	request string
	message string
	ticket  Ticket
	direct  bool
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
		message = durable.freeze_review(s.document, request, w.sender(), p.name, notes) or { return error(refused) }
		change(db, 'UPDATE drafts SET frozen=? WHERE owner=? AND request=?', [message, s.principal,
			request])!
	} else if route == 2 {
		message = b.frozen
		if !message.starts_with('{') && (!safe(message) || model.encode(message).len > 1024
			|| !message.starts_with('<sender kind="person" id="' + w.sender()[7..] + '"/>\n<document-comments document="' + s.document + '"')) {
			return error(refused)
		}
	}
	w.finish(db, t)!
	return Delivery{request, message, t, false}
}

fn (w Editor) sender() string {
	return model.sha(w.key + '/' + w.scope.principal)
}

fn (w Editor) delivery_current(d Delivery) bool {
	if !w.current(d.ticket) { return false }
	mut db, read := w.begin('read') or { return false }
	defer { db.close() }
	if read.grant.epoch != d.ticket.grant.epoch { return false }
	if d.direct {
		return w.direct_match(db,d) or { false }
	}
	b := batch(db, w.scope.principal) or { return false }
	if b.request != d.request || b.frozen != d.message {
		return delivered(db, w.scope.principal, d.request) or { false }
	}
	return true
}

fn (w Editor) enqueue(d Delivery, turns durable.TurnSession) ! {
	s := w.scope
	guard := fn [w, d] () bool { return w.delivery_current(d) }
	if d.message.starts_with('{') {
		turns.submit_document(s.root, s.product, s.session, s.document + ':' + d.request,
			w.sender(), d.message, guard) or { return error(refused) }
	} else {
		// An unacknowledged v1-v3 delivery may already have been placed
		// under this key. Preserve its original plain-text bytes on retry.
		turns.submit_review(s.root, s.product, s.session, s.document + ':' + d.request, d.message,
			guard) or { return error(refused) }
	}
}

// A private receipt never grants transcript access on its own.
pub fn (w Editor) sent_entry(request string, turns durable.TurnSession) !json2.Any {
	s := w.scope
	if !model.valid_uuid(request) || s.kind != 'person' { return error(refused) }
	mut db, t := w.begin('send')!
	defer { db.close() }
	if !delivered(db, s.principal, request)! { return error(refused) }
	w.finish(db, t)!
	return turns.placed_review(s.root, s.product, s.session, s.document + ':' + request,
		w.sender(), fn [w, t, request] () bool {
			if !w.current(t) { return false }
			mut reader, ticket := w.begin('read') or { return false }
			defer { reader.close() }
			return ticket.grant.epoch == t.grant.epoch
				&& (delivered(reader, w.scope.principal, request) or { false })
		}) or { return error(refused) }
}

fn (w Editor) acknowledge(d Delivery) ! {
	mut db, t := w.begin('send')!
	defer { db.close() }
	owner := w.scope.principal
	if !delivered(db, owner, d.request)! {
		if d.direct {
			if !w.direct_match(db,d)! { return error(refused) }
			change(db, 'DELETE FROM outgoing WHERE owner=? AND request=?', [owner,d.request])!
		} else {
			b := batch(db, owner)!
			if b.request != d.request || b.frozen != d.message { return error(refused) }
			clear(db, owner, d.request)!
		}
		change(db, 'INSERT INTO receipts VALUES(?,?)', [owner, d.request])!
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
