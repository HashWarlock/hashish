module durable

import hashish.internal.chord
import hashish.internal.model { digest, encode, field, parse_json, sha, str_field }
import hashish.internal.roomfs
import json2
import os
import rand
import time

struct TestReview {
	root     string
	session  string = rand.uuid_v4()
	document string = rand.uuid_v4()
	request  string = rand.uuid_v4()
	author   string = sha('per-document-test-alias')
}

fn review_root() !TestReview {
	root := os.join_path(os.temp_dir(),'hashish-delivery-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return TestReview{root:root}
}

fn (f TestReview) queue(mode string) !TurnSession {
	return open_turn_session(f.root,f.session,mode,'billing',TurnHost{
		model: 'local'
		version: 1
		authorize: fn (op string, id string) bool { return op == 'model' && id == 'local' }
		generate: fn (_ json2.Any) !json2.Any { return {'answer':json2.Any('Seen.')} }
	},[])
}

fn (f TestReview) key() string {
	return f.document + ':' + f.request
}

fn (f TestReview) place(t TurnSession, stored string, guard fn () bool) ! {
	t.submit_document(f.root,'billing',f.session,f.key(),f.author,stored,guard)!
}

fn (f TestReview) record(t TurnSession) !json2.Any {
	return t.placed_review(f.root,'billing',f.session,f.key(),f.author,fn () bool { return true })
}

fn test_long_delivery_survives_group_rollback_and_recovery() ! {
	f := review_root()!
	defer { os.rmdir_all(f.root) or {} }
	// Six escaped ASCII characters per quote and four bytes per scalar
	// in the note. The turn occupies more than one Chord page on disk.
	rows := []roomfs.Quoted{len:50,init:roomfs.Quoted{quote:'"'.repeat(2000),text:'😀'.repeat(4000)}}
	frozen := freeze_review(f.document,f.request,f.author,'A & B',rows)!
	t := f.queue('create')!
	defer { t.close() }
	if _ := t.submit('ordinary','x'.repeat(1024),'followUp') { assert false }
	mut counter := &FragmentGrant{}
	if _ := f.place(t,frozen,fn [mut counter] () bool {
		counter.calls++
		return counter.calls == 1
	}) { assert false }
	assert counter.calls == 2
	t.close()
	assert chord.watch(f.root,store_scope,f.session,2,100)!.len == 0
	retry := f.queue('write')!
	defer { retry.close() }
	assert retry.owner.state.requests.len == 0
	allowed := fn () bool { return true }
	mut timer := time.new_stopwatch()
	f.place(retry,frozen,allowed)!
	placed := timer.elapsed().milliseconds()
	parts := retry.owner.store.owner.revision - 2
	assert parts > 4 && parts <= 23
	before := f.record(retry)!
	assert str_field(before.as_map(),'kind') == review_entry_kind
	assert encode(field(field(before.as_map(),'data').as_map(),'drawn')) == frozen
	retry.close()
	timer.restart()
	resumed := f.queue('write')!
	defer { resumed.close() }
	elapsed := timer.elapsed().milliseconds()
	assert digest(before) == digest(f.record(resumed)!)
	f.place(resumed,frozen,allowed)!
	assert resumed.owner.state.requests.len == 1
	assert resumed.owner.state.messages.len == 1
	assert resumed.owner.store.owner.revision == 2 + parts
	resumed.step()!
	resumed.answer(f.key())!
	resumed.close()
	final := f.queue('write')!
	defer { final.close() }
	final.answer(f.key())!
	assert digest(before) == digest(f.record(final)!)
	println('Large review: ${frozen.len} bytes, ${parts} fragments, ${placed} ms to publish, ${elapsed} ms to reopen')
}

struct FragmentGrant {
mut:
	calls int
}

fn test_lost_or_reordered_parts_never_complete_a_turn() ! {
	f := review_root()!
	defer { os.rmdir_all(f.root) or {} }
	t := f.queue('create')!
	t.close()
	raw := encode({'owner':json2.Any('billing'),'replica':false,'commits':[json2.Any('å'.repeat(1100000))]})
	parts := store_fragments(raw)!
	assert parts.len == 3
	mut series := StoreFragments{}
	if _ := series.accept(parts[1].as_map(),true) { assert false }
	if _ := series.accept(parts[0].as_map(),false) { assert false }
	assert series.accept(parts[0].as_map(),true)!.len == 0
	if _ := series.accept(parts[0].as_map(),true) { assert false }
	if _ := series.accept(parts[2].as_map(),true) { assert false }
	if _ := series.accept({'owner':json2.Any('billing')},true) { assert false }
	mut wrong := parts[1].as_map().clone()
	wrong['fragment'] = sha('another packet')
	if _ := series.accept(wrong,true) { assert false }
	assert series.accept(parts[1].as_map(),true)!.len == 0
	assert encode(series.accept(parts[2].as_map(),true)!) == raw
	// A valid physical receipt on its own can never expose a partial turn.
	chord.commit(f.root,store_scope,f.session,2,'3',sha(encode(parts[0])),{'batch':parts[0]},[])!
	if broken := f.queue('write') {
		broken.close()
		assert false
	}
}

fn test_review_entry_scope_projection_and_retry_boundaries() ! {
	f := review_root()!
	defer { os.rmdir_all(f.root) or {} }
	t := f.queue('create')!
	defer { t.close() }
	row := roomfs.Quoted{quote:'word',text:'Question?'}
	frozen := freeze_review(f.document,f.request,f.author,'Subject',[row])!
	allowed := fn () bool { return true }
	data := parse_json(frozen)!.as_map()
	proposal := review_projection(f.key(),f.author,data)!
	changed := parse_json(encode(proposal).replace('<quote>word','<quote>forged'))!
	if _ := drawn_proposal(changed,f.key()) { assert false }
	if _ := drawn_proposal(proposal,'drawn:' + f.author[7..]) { assert false }
	if _ := t.submit_document(f.root,'other',f.session,f.key(),f.author,frozen,allowed) { assert false }
	if _ := f.place(t,frozen.replace('Question?', 'Question?","extra":"1'),allowed) { assert false }
	if _ := f.place(t,frozen.replace('"name":','"name":"Injected","name":'),allowed) { assert false }
	if _ := f.place(t,frozen,fn () bool { return false }) { assert false }
	assert t.owner.state.requests.len == 0
	t.submit('first','Start','followUp')!
	f.place(t,frozen,allowed)!
	if _ := f.record(t) { assert false }
	if _ := f.place(t,frozen.replace('Question?','Other'),allowed) { assert false }
	t.step()!
	assert f.record(t)!.as_map().len > 0
	if _ := t.placed_review(f.root,'billing',f.session,f.key(),sha('else'),allowed) { assert false }
	if _ := t.placed_review(f.root,'billing',f.session,f.key(),f.author,fn () bool { return false }) {
		assert false
	}
	assert t.owner.state.requests.len == 2
	big := []roomfs.Quoted{len:50,init:roomfs.Quoted{text:'"'.repeat(4000),deleted:true}}
	if _ := freeze_review(f.document,f.request,f.author,'Subject',big) { assert false }
}
