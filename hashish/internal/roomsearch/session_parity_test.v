module roomsearch

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, parse_json, sha, str_field }
import json2
import os
import rand

fn pi_page(index HistoryIndex, key HistoryKey, sample json2.Any) ! {
	data := sample.as_map()
	_, page := index.history(key, 'invo*', 0, 2)!
	assert page.indexed_through == field(data, 'indexedThrough').i64()
	assert page.hits.map(it.entry) == field(data, 'entries').as_array().map(it.i64())
	assert page.more == field(data, 'more').bool()
}

fn pi_range(index HistoryIndex, key HistoryKey, sample json2.Any, entries []json2.Any) !Bookmark {
	data := sample.as_map()
	current := index.lookup(key)!
	assert current.through == field(data, 'after').i64()
	mut records := []json2.Any{}
	mut marks := []string{}
	for row in entries {
		id := field(row.as_map(), 'id').i64()
		if id > current.through && id <= field(data, 'through').i64() {
			records << row
			marks << sha(id.str())
		}
	}
	batch, _ := history_batch(current, durable.LocalPage{ aligned: true, entries: records, marks: marks }, 0)
	assert batch.messages.map(it.entry) == field(data, 'entries').as_array().map(it.i64())
	assert batch.through == field(data, 'through').i64()
	return index.publish(key, batch)!
}

struct AccessTrace {
mut:
	queries map[string]int
	log     []string
}

fn pi_grant_trace(root string, session string, trace map[string]json2.Any) ! {
	rule := str_field(trace, 'rule')
	mut log := &AccessTrace{}
	host := open_sessions(root, 'billing', 'running', fn [session, rule, mut log] (_ string, _ string, name string, _ i64, action string) SearchAccess {
		if action == 'search' { return SearchAccess{ allowed: true } }
		if action != 'read' { return SearchAccess{} }
		log.queries[name]++
		if log.queries[name] > 1 { log.log << name }
		return SearchAccess{ allowed: name != session || (rule != 'deny' && (rule != 'revoke' || log.queries[name] == 1)) }
	})!
	defer { host.close() }
	person := host.person(SearchIdentity{sha('reader'), 'person', ''})!
	person.register(fn (_ string, _ i64, _ i64) ! {})!
	rows := person.search('invoice', 1)!
	assert rows.len == 1
	assert rows[0].session == str_field(trace, 'session')
	assert rows[0].entry == field(trace, 'entry').i64()
	assert log.log == field(trace, 'log').as_array().map(it.str())
}

fn test_pinned_feed_admission_ranges_history_visibility_and_repair() ! {
	root := os.join_path(os.temp_dir(), 'vroom-search-trace-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	raw := $embed_file('@VMODROOT/hashish/internal/roomsearch/testdata/pi-search-host.json').to_string()
	data := parse_json(raw)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	key := HistoryKey{str_field(data, 'session'), 1}
	other := HistoryKey{str_field(data, 'other'), 1}
	for row in field(data, 'admission').as_array() {
		worker := str_field(row.as_map(), 'kind') == 'worker'
		assert contracts.history_admit(worker, true, true, 1, true) == field(row.as_map(), 'allowed').bool()
	}
	mut entries := []json2.Any{}
	for row in field(data, 'projected').as_array() {
		record := field(row.as_map(), 'row')
		expected := field(row.as_map(), 'message')
		entries << record
		if m := spoken(record) {
			assert expected is map[string]json2.Any
			assert m.entry == field(expected.as_map(), 'entry').i64()
			assert m.at == field(expected.as_map(), 'messageAt').i64()
			assert m.role == str_field(expected.as_map(), 'role')
			assert m.text == str_field(expected.as_map(), 'text')
		} else {
			assert expected is json2.Null, record.str()
		}
	}
	assert entries.len == 9
	pages := field(data, 'pages').as_array()
	ranges := field(data, 'ranges').as_array()
	bounds := field(data, 'boundaries').as_array()
	assert pages.len == 6 && ranges.len == 3
	mut index := new_index(root, 'billing', true)!
	start := index.lookup(key)!
	first := pi_range(index, key, ranges[0], entries)!
	pi_page(index, key, pages[0])!
	message := spoken(entries[0]) or { return error('Missing fixture') }
	assert index.publish(key, HistoryBatch{start, 5, sha('5'), [message]})!.through == bounds[0].i64()
	gap := Bookmark{ ...start, through: 7 }
	assert index.publish(key, HistoryBatch{gap, 9, sha('9'), []})!.through == bounds[1].i64()
	before := pi_range(index, key, ranges[1], entries)!
	pi_page(index, key, pages[1])!
	if _ := index.publish(key, HistoryBatch{before, 14, sha('14'), [message]}) {
		assert false
	}
	assert index.trim(key, first, 2, sha('2'))!.removed
	index = new_index(root, 'billing', false)!
	assert index.publish(key, HistoryBatch{before, 15, sha('15'), []})!.removed
	pi_page(index, key, pages[2])!
	stale := index.lookup(key)!
	cut := index.trim(key, stale, 4, sha('4'))!
	assert cut.generation != stale.generation
	assert index.publish(key, HistoryBatch{stale, 16, sha('16'), []})!.removed
	pi_page(index, key, pages[3])!
	pending := pi_range(index, key, ranges[2], entries)!
	pi_page(index, key, pages[4])!
	index.publish(other, HistoryBatch{index.lookup(other)!, 2, sha('2'), [message]})!
	for trace in field(data, 'traces').as_array() {
		pi_grant_trace(root, key.session, trace.as_map())!
	}
	index.remove(key.session)!
	assert index.publish(key, HistoryBatch{pending, 15, sha('15'), []})!.removed
	index = new_index(root, 'billing', false)!
	assert index.lookup(key)!.removed
	pi_page(index, key, pages[5])!
	assert index.lookup(other)!.through == 2
}

fn test_history_decisions_match_exhaustive_small_transitions() {
	for current in -1 .. 8 {
		for after in -1 .. 8 {
			for through in -1 .. 8 {
				for flags in 0 .. 4 {
					next := contracts.history_advance(current, after, through, flags & 1 != 0, flags & 2 != 0)
					if flags != 1 || current < 0 || after < 0 || through < after {
						assert next == -1
					} else if after > current || through <= current {
						assert next == current
					} else {
						assert next == through
						assert contracts.history_advance(next, after, through, true, false) == next
					}
				}
			}
		}
	}
	for bits in 0 .. 16 {
		assert contracts.history_visible(bits & 1 != 0, bits & 2 != 0, bits & 4 != 0, bits & 8 != 0) == (bits != 1)
		assert contracts.history_command(bits & 1 != 0, bits & 2 != 0, bits & 4 != 0, bits & 8 != 0) == (bits == 15)
	}
	assert !contracts.history_admit(true, true, true, 9007199254740992, true)
	assert !contracts.history_entry(0, 9007199254740992, 9007199254740991)
}
