module roomreviews

import encoding.utf16
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.sqlite

// External review clients save anchors in their own draft store. Deleted
// selections explicitly have no endpoints. No caller can specify a quote.
pub struct PassageComment {
pub:
	start   int
	end     int
	text    string
	deleted bool
}

// Document and owner are part of the namespace. Reserve a distinct UUID
// version so a client-chosen string cannot collide with a local v4 draft.
fn (w Editor) request_key(request string) !string {
	if request.len !in 1 .. 641 || !utf8.validate_str(request) || request.contains_u8(0)
		|| request.len_utf8() > 160 { return error(refused) }
	key := model.sha(w.sender() + '/' + request)[7..]
	return key[..8] + '-' + key[8..12] + '-8' + key[13..16] + '-8' + key[17..20] + '-' + key[20..32]
}

fn (w Editor) direct_match(db &sqlite.Connection, d Delivery) !bool {
	rows := read_rows(db, 'SELECT frozen FROM outgoing WHERE owner=? AND request=?',
		[w.scope.principal,d.request],1)!
	if rows.len == 0 { return delivered(db,w.scope.principal,d.request) }
	return rows[0][0] == d.message
}

fn (w Editor) project_passages(db &sqlite.Connection, id string, revision int, comments []PassageComment) !string {
	p := page(db)!
	history := movements(db,p,revision) or { return error('invalid/textMoved') }
	source := utf16.encode(p.body)
	mut notes := []roomfs.Quoted{cap:comments.len}
	for comment in comments {
		if !valid_note(comment.text) { return error(refused) }
		mut lo,mut hi := comment.start,comment.end
		if comment.deleted {
			if lo != 0 || hi != 0 { return error(refused) }
		} else {
			if lo < 0 || hi <= lo { return error(refused) }
			mut gone := false
			for move in history {
				lo,hi,gone = move.range(lo,hi,gone)!
			}
			if hi > p.units { return error(refused) }
		}
		notes << live_quote(source,lo,hi,comment.text)!
	}
	return durable.freeze_review(w.scope.document,id,w.sender(),p.name,notes) or {
		if roomfs.comments_text(w.scope.document,p.name,notes).len_utf8() > 1000000 {
			return error('invalid/tooLong')
		}
		return error(refused)
	}
}

fn (w Editor) prepare_passages(id string, revision int, comments []PassageComment) !Delivery {
	mut db, t := w.begin('send')!
	defer { db.close() }
	owner := w.scope.principal
	if delivered(db,owner,id)! {
		w.finish(db,t)!
		return Delivery{id,'',t,true}
	}
	db.exec('CREATE TABLE IF NOT EXISTS outgoing (owner TEXT, request TEXT,
		frozen TEXT NOT NULL, PRIMARY KEY(owner,request))')!
	prior := read_rows(db,'SELECT frozen FROM outgoing WHERE owner=? AND request=?',[owner,id],1)!
	mut message := ''
	if prior.len == 1 {
		message = prior[0][0]
		if !message.starts_with('{') { return error(refused) }
	} else {
		if number(read_rows(db,'SELECT count(*) FROM outgoing',[],1)![0][0])! >= 64 {
			return error(refused)
		}
		message = w.project_passages(db,id,revision,comments)!
		change(db,'INSERT INTO outgoing VALUES(?,?,?)',[owner,id,message])!
	}
	w.finish(db,t)!
	return Delivery{id,message,t,true}
}

// A retry uses the original frozen content, even if the document has since
// changed or folded. Existing private notes are independent of the batch.
pub fn (w Editor) send_passages(request string, revision int, comments []PassageComment,
	turns durable.TurnSession) !string {
	s := w.scope
	if s.kind != 'person' || !turns.review_target(s.root,s.product,s.session)
		|| !contracts.document_batch(false,comments.len) { return error(refused) }
	id := w.request_key(request)!
	d := w.prepare_passages(id,revision,comments)!
	if d.message != '' {
		w.enqueue(d,turns)!
		w.acknowledge(d)!
	}
	return id
}
