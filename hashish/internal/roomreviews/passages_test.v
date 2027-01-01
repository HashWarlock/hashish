module roomreviews

import hashish.internal.durable
import hashish.internal.model { encode, sha }
import hashish.internal.roomfs
import json2
import os
import rand

fn passage_scope() !Scope {
	dir := os.join_path(os.temp_dir(), 'vroom-passages-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	return Scope{dir, 'billing', rand.uuid_v4(), rand.uuid_v4(), 'person', sha('anna')}
}

fn passage_editor(s Scope) !Editor {
	return open(s, fn (_ Check) Grant { return Grant{true, true, true, 1, 4102444800000} })
}

fn passage_queue(s Scope, mode string) !durable.TurnSession {
	return durable.open_turn_session(s.root, s.session, mode, s.product, durable.TurnHost{
		model: 'local'
		version: 1
		authorize: fn (action string, id string) bool { return action == 'model' && id == 'local' }
		generate: fn (_ json2.Any) !json2.Any {
			return {'answer': json2.Any('Seen.')}
		}
	}, [])!
}

fn test_rebased_comments_retry_after_crash_preserves_other_notes() ! {
	s := passage_scope()!
	defer { os.rmdir_all(s.root) or {} }
	w := passage_editor(s)!
	w.create('Plan', 'Ship then rest')!
	private_id := w.note('', 1, 0, 4, 'private')!
	comments := [PassageComment{0, 4, 'first', false}, PassageComment{10, 14, 'last', false},
		PassageComment{0, 0, 'earlier', true}]
	w.type_at(1, 0, 0, 'Now ' )!
	w.type_at(2, 14, 18, '')!
	q := passage_queue(s, 'create')!
	id := w.request_key('r1')!
	d := w.prepare_passages(id, 1, comments)!
	w.enqueue(d, q)!
	if _ := w.sent_entry(id, q) { assert false }
	q.close()
	w.write(3, 'New')!
	w.fold()!
	reopened := passage_editor(s)!
	second := passage_queue(s, 'write')!
	defer { second.close() }
	assert reopened.send_passages('r1', 1, comments, second)! == id
	assert reopened.send_passages('r1', 1, comments, second)! == id
	second.step()!
	sent := reopened.sent_entry(id, second)!.as_map()['data']!.as_map()['drawn']!
	assert encode(sent) == d.message
	assert !d.message.contains('private') && !d.message.contains('rest')
	rows := sent.as_map()['comments']!.as_array()
	assert rows[0].as_map()['quote']!.str() == 'Ship'
	assert rows[1].as_map()['deleted']!.bool() && rows[2].as_map()['deleted']!.bool()
	assert reopened.view()!.request == private_id
	other := passage_editor(Scope{...s, principal: sha('ben')})!
	if _ := other.sent_entry(id, second) { assert false }
	blocked := open(s, fn (c Check) Grant { return Grant{true, c.action != 'send', true, 1, 4102444800000} })!
	if _ := blocked.sent_entry(id, second) { assert false }
	if _ := blocked.send_passages('r1', 1, comments, second) { assert false }
	if _ := reopened.send_passages('new', 1, comments, second) { assert false }
	assert second.view()!.as_map()['submissions']!.as_array().len == 1
}

fn test_reject_malformed_selections_and_retire_only_one_document() ! {
	s := passage_scope()!
	defer { os.rmdir_all(s.root) or {} }
	w := passage_editor(s)!
	w.create('Plan', '😀 done')!
	other := passage_editor(Scope{...s, document: rand.uuid_v4()})!
	other.create('Next', 'Next')!
	q := passage_queue(s, 'create')!
	defer { q.close() }
	for bad in [PassageComment{0, 1, 'half', false}, PassageComment{0, 2, 'hidden', true},
		PassageComment{2, 8, 'past', false}, PassageComment{0, 2, ' ', false}] {
		if _ := w.send_passages('r', 1, [bad], q) { assert false }
	}
	good := [PassageComment{0, 2, 'OK', false}]
	for invalid in ['', 'a'.repeat(161), 'a\x00b'] {
		if _ := w.send_passages(invalid, 1, good, q) { assert false }
	}
	assert q.view()!.as_map()['submissions']!.as_array().len == 0
	id := w.send_passages('r', 1, good, q)!
	q.step()!
	assert encode(w.sent_entry(id, q)!).contains('😀')
	w.prepare_passages(w.request_key('queued')!, 1, good)!
	w.note('', 1, 0, 2, 'local')!
	read := open(s, fn (c Check) Grant { return Grant{true, c.action == 'read', true, 1, 4102444800000} })!
	if _ := read.retire() { assert false }
	assert read.view()!.notes.len == 1
	w.retire()!
	w.retire()!
	if _ := read.view() { assert false }
	if _ := w.create('Plan', 'again') { assert false }
	if _ := w.sent_entry(id, q) { assert false }
	if _ := w.send_passages('queued', 1, good, q) { assert false }
	assert other.view()!.markdown == 'Next'
	assert other.send_passages('r', 1, good, q)! != id
}

fn test_incremental_text_never_exposes_an_overwritten_value() ! {
	s := passage_scope()!
	defer { os.rmdir_all(s.root) or {} }
	w := passage_editor(s)!
	w.create('Plan', '🟡 first')!
	assert w.delta(0)! == TextDelta{1, true, 0, 0, '🟡 first'}
	assert w.delta(1)! == TextDelta{1, false, 0, 0, ''}
	w.write(1, '🟡 second')!
	assert w.delta(1)! == TextDelta{2, false, 3, 8, 'second'}
	w.type_at(2, 0, 2, '😀')!
	assert w.delta(2)! == TextDelta{3, false, 0, 2, '😀'}
	assert w.delta(1)! == TextDelta{3, true, 0, 0, '😀 second'}
	w.fold()!
	assert w.delta(2)! == TextDelta{3, true, 0, 0, '😀 second'}
	w.edit([roomfs.Edit{old: 'second', new: 'intermediate'},
		roomfs.Edit{old: 'intermediate', new: 'third'}])!
	assert w.delta(3)! == TextDelta{4, true, 0, 0, '😀 third'}
	if _ := w.delta(5) { assert false }
	w.retire()!
	if _ := w.delta(4) { assert false }
}

fn test_legacy_unacknowledged_xml_is_not_rewritten_as_a_second_turn() ! {
	s := passage_scope()!
	defer { os.rmdir_all(s.root) or {} }
	w := passage_editor(s)!
	w.create('Plan', 'Ship')!
	id := w.note('', 1, 0, 4, 'When?')!
	mut db, ticket := w.begin('send')!
	legacy := '<sender kind="person" id="' + w.sender()[7..] + '"/>\n' +
		roomfs.comments_text(s.document, 'Plan', w.quoted(db, page(db)!)!)
	change(db, 'UPDATE drafts SET frozen=? WHERE request=?', [legacy, id])!
	w.finish(db, ticket)!
	db.close()
	q := passage_queue(s, 'create')!
	key := s.document + ':' + id
	q.submit_review(s.root, s.product, s.session, key, legacy, fn () bool { return true })!
	q.close()
	next := passage_queue(s, 'write')!
	defer { next.close() }
	w.send(id, next)!
	next.step()!
	next.answer(key)!
	assert w.view()!.request == ''
	assert next.view()!.as_map()['submissions']!.as_array().len == 1
	if _ := w.sent_entry(id, next) { assert false }
}
