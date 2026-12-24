module durable

import hashish.internal.model { encode, field, parse_json, str_field }
import json2

fn memory_files(raw json2.Any) map[string]string {
	mut out := map[string]string{}
	for name, data in raw.as_map() { out[name] = data.str() }
	return out
}

fn test_staged_commits_match_every_pinned_pi_store_or_fail_closed() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-jsonl-commit.json').to_string()
	examples := field(parse_json(raw)!.as_map(), 'cases').as_array()
	mut published := 0
	mut rejected := 0
	for example in examples {
		item := example.as_map()
		name := str_field(item, 'name')
		request := field(item, 'request').as_map()
		seed := memory_files(field(item, 'files'))
		mut store := new_staged_store(seed)!
		change := '{"op":"commit","batches":' + encode(field(request, 'batches')) + '}'
		if _ := store.exchange(change) {
			assert !field(item, 'refused').bool(), name
		} else {
			assert field(item, 'refused').bool(), name
			assert store.is_closed() && !store.publish_ready()
			if _ := store.staged_files() { assert false, name }
			rejected++
			continue
		}
		final_seq := field(request, 'expectedSequence').i64() + field(item, 'stored').int()
		receipt := store.exchange('{"op":"publish","expectedSequence":' + final_seq.str() + '}')!.as_map()
		assert field(receipt, 'lastSequence').i64() == final_seq
		assert field(receipt, 'stored').int() == field(item, 'stored').int()
		assert store.publish_ready() && store.is_closed()
		output := store.staged_files() or {
			assert false, name + ' ' + err.msg()
			return
		}
		assert output == memory_files(field(item, 'reclaimed')), name
		assert seed == memory_files(field(item, 'files')), name
		published++
	}
	assert published == 17 && rejected == 17
}

fn test_journal_requires_a_clean_end_and_exact_revision() ! {
	for bad in ['{}','{"op":"mintId","bad":1}', '{"op":"publish","expectedSequence":0}',
		'{"op":"publish","expectedSequence":0.99999999999999999}',
		'{"op":"publish","expectedSequence":1,"expectedSequence":1}'] {
		mut store := new_staged_store(map[string]string{})!
		store.exchange('{"op":"commit","batches":[[]]}')!
		if _ := store.exchange(bad) { assert false, bad }
		assert store.is_closed() && !store.publish_ready()
		if _ := store.exchange('{"op":"publish","expectedSequence":1}') { assert false }
		if _ := store.staged_files() { assert false }
	}
	mut pending := new_staged_store(map[string]string{})!
	pending.exchange('{"op":"prepareCommit","writes":[]}')!
	if _ := pending.exchange('{"op":"publish","expectedSequence":0}') { assert false }
	assert pending.is_closed() && !pending.publish_ready()
	mut temp := new_memory_store()
	if _ := temp.exchange('{"op":"publish","expectedSequence":0}') { assert false }
	assert !temp.is_closed() && !temp.publish_ready()
	mut empty := new_staged_store(map[string]string{})!
	empty.exchange('{"op":"publish","expectedSequence":0}')!
	assert empty.staged_files()! == {'main.jsonl': ''}
}

fn test_journal_keeps_gaps_and_never_encodes_a_discarded_or_repeated_apply() ! {
	mut store := new_staged_store(map[string]string{})!
	store.exchange('{"op":"prepareCommit","seq":19,"writes":[]}')!
	store.discard()!
	store.exchange('{"op":"prepareCommit","seq":7,"writes":[{"type":"conversation","value":{"id":1}}]}')!
	installed := store.apply()!
	assert installed == 7
	repeated := store.apply()!
	assert repeated == 7
	store.exchange('{"op":"commit","batches":[[],[]]}')!
	if _ := store.staged_files() { assert false }
	store.exchange('{"op":"publish","expectedSequence":9}')!
	assert store.publish_ready()
	out := store.staged_files()!
	assert out['main.jsonl'].count('\n') == 3
	assert out['main.jsonl'].starts_with('{"format":1,"type":"commit","seq":7,')
	mut reopened := open_memory_store(out)!
	minted := reopened.mint_id()!
	assert minted == 2
	next_seq := reopened.prepare_commit([]json2.Any{}, none)!.seq
	assert next_seq == 10
	store.close()
	if _ := store.staged_files() { assert false }
}

fn test_direct_staged_commit_refusal_never_exposes_its_prefix() ! {
	mut store := new_staged_store(map[string]string{})!
	root := parse_json('[{"type":"conversation","value":{"id":1}}]')!.as_array()
	receive := fn (_ int, _ i64) {
		assert false, 'A rejected staged prefix must never reach a callback'
	}
	if _ := store.commit([root, root], receive) { assert false }
	assert !store.publish_ready() && store.is_closed()
	if _ := store.exchange('{"op":"publish","expectedSequence":1}') { assert false }
	if _ := store.staged_files() { assert false }
}

struct MemoryJournalReceipts {
mut:
	accepted []i64
}

fn test_memory_commit_retains_its_own_data_for_publication() ! {
	mut store := new_staged_store(map[string]string{})!
	writes := parse_json('[{"type":"entry","value":{"id":5,"conversationId":1,"data":{"n":6}}}]')!.as_array()
	mut receipts := &MemoryJournalReceipts{}
	store.commit([writes], fn [mut receipts] (idx int, seq i64) {
		assert idx == 0
		receipts.accepted << seq
	})!
	assert receipts.accepted == [i64(1)]
	mut caller := writes[0].as_map()['value']!.as_map()['data']!.as_map()
	caller['n'] = 55
	store.exchange('{"op":"publish","expectedSequence":1}')!
	log := store.staged_files()!
	assert log['main.jsonl'].contains('"n":6')
	assert !log['main.jsonl'].contains('"n":55')
}

fn test_publication_checks_history_even_when_current_content_matches() ! {
	for index in ['revision', 'address', 'lifetime'] {
		mut store := new_staged_store(map[string]string{})!
		store.exchange('{"op":"commit","batches":[[{"type":"document.create","record":{"id":4,"kind":"review","scope":{"kind":"conversation","conversationId":1},"history":"rewindable","fork":"asOf"},"content":{"kind":"base","version":1,"value":{"status":"draft"}}}]]}')!
		store.exchange('{"op":"publish","expectedSequence":1}')!
		store.staged_files()!
		match index {
			'revision' { store.state.revisions.delete(4) }
			'address' { store.state.by_address.clear() }
			else { store.state.lifetimes.delete(4) }
		}
		if _ := store.staged_files() { assert false, index }
	}
}
