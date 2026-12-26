module durable

import hashish.internal.model { encode, field, parse_json, render, str_field }
import hashish.internal.storage
import json2
import os
import rand
import time

const pd_name = 'notes.note'
const pd_owner = 'app.store'
const pd_file = 'notes.sqlite'

fn pd_tmp() !string {
	root := os.join_path(os.temp_dir(), 'vroom-persistence-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn pd_reference() !map[string]json2.Any {
	ref := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-persistence.json').to_string())!.as_map()
	assert str_field(ref, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert str_field(ref, 'owner') == pd_owner && field(ref, 'checkpoint').int() == 2
	return ref
}

fn pd_defs() !string {
	return encode(field(pd_reference()!, 'declarations'))
}

fn pd_open(root string, mode string) !PiDocuments {
	return open_pi_documents(root, pd_file, mode, pd_owner, pd_defs()!, 2)!
}

fn pd_batch(index int) !string {
	return encode(field(pd_reference()!, 'batches').as_array()[index])
}

fn pd_entry(key string, id i64, revision i64, n int) string {
	return '{"name":"notes.note","key":"${key}","id":${id},"revision":${revision},"value":{"title":"","n":${n}}}'
}

fn pd_frame(store PiDocuments) !json2.Any {
	mut keys := []string{}
	mut rows := []json2.Any{}
	mut cursor := ?string(none)
	for {
		page := store.keys(pd_name, cursor, 2)!
		if page.len == 0 { break }
		assert page.len <= 2 && keys.len < 16
		for key in page {
			rows << store.get(pd_name, key)!
			keys << key
		}
		cursor = page.last()
	}
	return {
		'sequence': json2.Any(store.sequence()!)
		'rows':     rows
		'keys':     keys.map(json2.Any(it))
	}
}

fn pd_outbox(store PiDocuments) !json2.Any {
	entries := store.file.db.query('SELECT seq,format,next_id,writes FROM chord_outbox ORDER BY seq', [])!
	mut rows := []json2.Any{}
	for entry in entries {
		assert entry[1] == '1'
		rows << json2.Any({
			'seq':    json2.Any(entry[0].i64())
			'nextId': entry[2].i64()
			'writes': parse_json(entry[3])!
		})
	}
	return rows
}

fn test_pi_documents_reopen_matches_both_pinned_hosts() ! {
	root := pd_tmp()!
	defer { os.rmdir_all(root) or {} }
	suite := pd_reference()!
	frames := field(suite, 'frames').as_array()
	commits := field(suite, 'commits').as_array()
	batches := field(suite, 'batches').as_array()
	assert commits.len == 8 && frames.len == 9 && batches.len == 8
	first := pd_open(root, 'create')!
	assert first.get(pd_name, 'a')! is json2.Null
	assert render(pd_frame(first)!, .canonical) == render(frames[0], .canonical)
	first.close()
	for i, batch in batches {
		writer := pd_open(root, 'write')!
		assert writer.commit(i, encode(batch))! == i + 1
		writer.close()
		reader := pd_open(root, 'read')!
		assert render(pd_frame(reader)!, .canonical) == render(frames[i + 1], .canonical)
		assert render(pd_outbox(reader)!, .canonical) == render(commits[..i + 1], .canonical)
		if i == 3 {
			assert reader.file.db.query('SELECT seq,kind FROM chord_revisions', [])! == [[
				'4',
				'base',
			]]
		}
		if i == 6 {
			assert reader.get(pd_name, 'a')! is json2.Null
			assert reader.file.db.query('SELECT id FROM chord_documents WHERE id<=4', [])!.len == 0
			assert reader.file.db.query('SELECT seq FROM chord_revisions WHERE document_id<=4', [])!.len == 0
		}
		reader.close()
	}
}

fn test_pi_documents_replacement_and_competing_writer() ! {
	root := pd_tmp()!
	defer { os.rmdir_all(root) or {} }
	first := pd_open(root, 'create')!
	defer { first.close() }
	other := pd_open(root, 'write')!
	defer { other.close() }
	assert first.commit(0, pd_batch(0)!)! == 1
	if _ := other.commit(0, pd_batch(0)!) {
		assert false
	} else {
		assert err.msg() == pd_conflict
	}
	assert other.commit(1, '[{"name":"notes.note","key":"a","id":2,"revision":1,"retire":true,"value":{"title":"","n":10}}]')! == 2
	if _ := first.commit(2, pd_batch(1)!) {
		assert false
	} else {
		assert err.msg() == pd_conflict
	}
	assert first.sequence()! == 2
	assert other.commit(2, '[' + pd_entry('a', 3, 1, 12) + ']')! == 3
	assert str_field(first.get(pd_name, 'a')!.as_map()['value']!.as_map(), 'title') == ''
	assert first.get(pd_name, 'a')!.as_map()['value']!.as_map()['n']!.int() == 12
	copy := other
	other.close()
	if _ := copy.sequence() {
		assert false
	} else {
		assert err.msg() == pd_closed
	}
	if _ := copy.commit(3, pd_batch(0)!) {
		assert false
	}
}

fn test_pi_documents_isolation_read_only_and_atomic_refusal() ! {
	root := pd_tmp()!
	defer { os.rmdir_all(root) or {} }
	if _ := pd_open(root, 'read') {
		assert false
	}
	if _ := pd_open(root, 'write') {
		assert false
	}
	assert !os.exists(os.join_path(root, pd_file))
	if _ := open_pi_documents(root, '../bad.sqlite', 'create', pd_owner, pd_defs()!, 2) {
		assert false
	}
	if _ := open_pi_documents(root, pd_file, 'create', pd_owner, pd_defs()!, 65) {
		assert false
	}
	s := pd_open(root, 'create')!
	defer { s.close() }
	if _ := pd_open(root, 'create') {
		assert false
	}
	assert s.commit(0, pd_batch(0)!)! == 1
	reader := pd_open(root, 'read')!
	defer { reader.close() }
	if _ := reader.commit(1, pd_batch(1)!) {
		assert false
	}
	if _ := reader.keys(pd_name, none, 257) {
		assert false
	}
	if _ := reader.get('chord.jobs', 'a') {
		assert false
	}
	valid := pd_entry('b', 0, 0, 2)
	for bad in [valid, pd_entry('a', 2, 2, 9), pd_entry('a', 2, 1, 12).replace('"n":12', '"n":"bad"'),
		'{"name":"notes.note","key":"a","id":2,"revision":1}',
		pd_entry('c', 0, 0, 1).replace('"n":1', '"n":1,"n":2'),
		pd_entry('c', 0, 0, 1).replace('"id":0', '"id":false'),
		pd_entry('c', 0, 0, 1).replace('"id":0', '"id":1.25')] {
		if _ := s.commit(1, '[' + valid + ',' + bad + ']') {
			assert false
		}
		assert reader.sequence()! == 1
		assert reader.keys(pd_name, none, 3)! == ['a']
	}
	different := open_pi_documents(root, pd_file, 'write', 'another', pd_defs()!, 2)!
	defer { different.close() }
	assert different.keys(pd_name, none, 4)!.len == 0
	assert different.get(pd_name, 'a')! is json2.Null
	assert different.commit(1, '[' + pd_entry('a', 0, 0, 42) + ']')! == 2
	assert reader.get(pd_name, 'a')!.as_map()['value']!.as_map()['n']!.int() == 1
	assert different.get(pd_name, 'a')!.as_map()['value']!.as_map()['n']!.int() == 42
	assert s.commit(2, '[{"name":"notes.note","key":"absent","id":0,"revision":0,"retire":true}]')! == 2
	assert pd_outbox(s)!.as_array().len == 2
}

fn test_pi_documents_rollback_after_retirement_and_allocations() ! {
	root := pd_tmp()!
	defer { os.rmdir_all(root) or {} }
	s := pd_open(root, 'create')!
	defer { s.close() }
	for i in 0 .. 4 {
		assert s.commit(i, pd_batch(i)!)! == i + 1
	}
	before := render(pd_frame(s)!, .canonical)
	log := render(pd_outbox(s)!, .canonical)
	// A dangling revision at the second new ID causes the final creation
	// to fail after both the retirement and the first creation executed.
	s.file.db.exec("INSERT INTO chord_revisions VALUES(4,5,'base',1,'{}')")!
	if _ := s.commit(4, pd_batch(4)!) {
		assert false
	}
	assert render(pd_frame(s)!, .canonical) == before
	assert render(pd_outbox(s)!, .canonical) == log
	assert s.file.db.query('SELECT next_id FROM chord_meta', [])! == [['3']]
	s.file.db.exec('DELETE FROM chord_revisions WHERE document_id=4')!
	assert s.commit(4, pd_batch(4)!)! == 5
	assert s.get(pd_name, 'a')!.as_map()['stored']!.as_map()['id']!.int() == 4
}

fn test_pi_documents_reject_mismatched_versions_unsafe_schema_and_corrupt_chains() ! {
	root := pd_tmp()!
	defer { os.rmdir_all(root) or {} }
	def := pd_defs()!
	s := pd_open(root, 'create')!
	defer { s.close() }
	assert s.commit(0, pd_batch(0)!)! == 1
	assert s.commit(1, pd_batch(1)!)! == 2
	for changed in [def.replace('"version":1', '"version":2'), def.replace('"title"', '"headline"')] {
		assert changed != def
		v := open_pi_documents(root, pd_file, 'write', pd_owner, changed, 2)!
		if _ := v.get(pd_name, 'a') {
			assert false
		} else {
			assert err.msg() == doc_changed
		}
		if _ := v.commit(2, '[{"name":"notes.note","key":"a","id":2,"revision":2,"retire":true}]') {
			assert false
		}
		v.close()
	}
	for pair in [
		["UPDATE chord_documents SET host='other'", 'UPDATE chord_documents SET host=NULL'],
		["UPDATE chord_revisions SET kind='delta' WHERE seq=1",
			"UPDATE chord_revisions SET kind='base' WHERE seq=1"],
		['UPDATE chord_revisions SET version=2 WHERE seq=2',
			'UPDATE chord_revisions SET version=1 WHERE seq=2'],
		['UPDATE chord_revisions SET content=\'[["#",1,["n"]]]\' WHERE seq=2',
			'UPDATE chord_revisions SET content=\'[["s",["n"],2]]\' WHERE seq=2'],
		['UPDATE chord_documents SET revision=1', 'UPDATE chord_documents SET revision=2'],
		['UPDATE chord_meta SET next_id=2', 'UPDATE chord_meta SET next_id=3'],
		['UPDATE chord_store_schema SET version=5', 'UPDATE chord_store_schema SET version=4'],
		['CREATE TRIGGER pi_bad AFTER UPDATE ON chord_meta BEGIN DELETE FROM chord_revisions; END',
			'DROP TRIGGER pi_bad'],
	] {
		s.file.db.exec(pair[0])!
		if _ := s.get(pd_name, 'a') {
			assert false
		}
		if _ := s.commit(2, pd_batch(2)!) {
			assert false
		}
		s.file.db.exec(pair[1])!
		assert s.get(pd_name, 'a')!.as_map()['value']!.as_map()['n']!.int() == 2
	}
	s.close()
	assert os.is_file(os.join_path(root, pd_file))
}

fn test_pi_documents_singleton_disabled_outbox_and_checkpoint_every_change() ! {
	root := pd_tmp()!
	defer { os.rmdir_all(root) or {} }
	def := pd_defs()!.replace('"keyed":true', '"keyed":false')
	s := open_pi_documents(root, pd_file, 'create', pd_owner, def, 0)!
	defer { s.close() }
	s.file.db.exec('UPDATE chord_meta SET outbox=0')!
	assert s.commit(0, '[' + pd_entry('', 0, 0, 2) + ']')! == 1
	assert s.commit(1, '[' + pd_entry('', 2, 1, 3) + ']')! == 2
	assert s.keys(pd_name, none, 1)! == ['']
	assert s.keys(pd_name, '', 1)!.len == 0
	assert s.get(pd_name, '')!.as_map()['stored']!.as_map()['deltasSinceBase']!.int() == 0
	assert pd_outbox(s)!.as_array().len == 0
	s.close()
	mut db := storage.open_pi_file(root, pd_file, 'read')!
	defer { db.close() }
	assert db.query('PRAGMA integrity_check', [])! == [['ok']]
	assert db.query('SELECT seq,kind FROM chord_revisions', [])! == [['2', 'base']]
}

fn test_pi_documents_recovery_timing() ! {
	root := pd_tmp()!
	defer { os.rmdir_all(root) or {} }
	defs := pd_defs()!
	ref := pd_reference()!
	batches := field(ref, 'batches').as_array().map(encode(it))
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{cap: 100}
	for round in 0 .. (if measuring { 110 } else { 1 }) {
		file := 'pd-${round}.sqlite'
		writer := open_pi_documents(root, file, 'create', pd_owner, defs, 2)!
		timer := time.new_stopwatch()
		for i in 0 .. 3 {
			seq := writer.commit(i, batches[i])!
			assert seq == i + 1
		}
		writer.close()
		again := open_pi_documents(root, file, 'write', pd_owner, defs, 2)!
		recovered := again.get(pd_name, 'a')!
		sequence := again.commit(3, batches[3])!
		again.close()
		reader := open_pi_documents(root, file, 'read', pd_owner, defs, 2)!
		final := reader.get(pd_name, 'a')!
		reader.close()
		elapsed := timer.elapsed().nanoseconds()
		assert sequence == 4
		for index, value in [recovered, final] {
			phase := field(ref, 'frames').as_array()[index + 3]
			want := field(phase.as_map(), 'rows').as_array()[0]
			assert render(value, .canonical) == render(want, .canonical)
		}
		if round >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'commits': json2.Any(4)
		'deltas':  2
		'reopens': 2
		'warmup':  10
		'samples': samples.len
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(samples.map(json2.Any(it)))
	}))
}

fn test_pi_document_replay_budgets_span_the_whole_read_set() ! {
	root := pd_tmp()!
	defer { os.rmdir_all(root) or {} }
	s := pd_open(root, 'create')!
	defer { s.close() }
	assert s.commit(0, pd_batch(0)!)! == 1
	assert s.commit(1, pd_batch(1)!)! == 2
	mut host := s.file
	head := host.begin(false)!
	defer { host.rollback() }
	mut first := PiDocBudget{}
	row := host.load(head, pd_name, 'a', mut first)!
	assert first.bytes == recovery_max_bytes - row.bytes
	assert first.edits.work < jsonl_delta_work
	mut limited := PiDocBudget{ bytes: row.bytes }
	host.load(head, pd_name, 'a', mut limited)!
	assert limited.bytes == 0
	if _ := host.load(head, pd_name, 'a', mut limited) {
		assert false
	}
	mut edits := PiDocBudget{ edits: JsonlEditBudget{ work: jsonl_delta_work - first.edits.work } }
	host.load(head, pd_name, 'a', mut edits)!
	assert edits.edits.work == 0
	if _ := host.load(head, pd_name, 'a', mut edits) {
		assert false
	}
}
