module roomsearch

import hashish.internal.chord
import hashish.internal.model { encode, field, parse_json, sha, str_field }
import hashish.internal.storage
import time
import json2
import os
import rand

// Use immutable commits with controlled timestamps. Two rooms deliberately
// tie on rank and timestamp. Pi and V must then break ties identically.
fn seed_reference_room(root string, room string, messages []json2.Any) ! {
	for i in 0 .. messages.len + 1 {
		mut entry := {
			'action': json2.Any('create')
			'revision': i + 1
		}
		if i > 0 {
			row := messages[i - 1].as_map()
			assert field(row, 'entry').int() == i + 1
			entry['action'] = if str_field(row, 'role') == 'assistant' { 'respond' } else { 'message' }
			entry['at'] = field(row, 'at')
			entry['message'] = field(row, 'text')
		}
		request := 'reference-' + i.str()
		summary := {
			'product': json2.Any('demo')
			'id': room
			'title': 'Session ' + room[0..2]
			'archived': false
			'revision': i + 1
		}
		chord.commit(root, 'demo', room, i, request, sha(request), {
			'summary': json2.Any(summary)
			'entry-' + (i+1).str(): json2.Any(entry)
		}, [])!
	}
}

fn test_roam_ranked_search_pages_against_pinned_database() ! {
	root := os.join_path(os.temp_dir(), 'search-parity-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	raw := $embed_file('@VMODROOT/hashish/internal/roomsearch/testdata/pi-search.json').to_string()
	fixture := parse_json(raw)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	rows := field(fixture, 'rows').as_array()
	for index, room in field(fixture, 'sessions').as_array() {
		seed_reference_room(root, room.str(), rows[index].as_array())!
	}
	queries := field(fixture, 'queries').as_array()
	assert queries.len == 31
	for i, sample in queries {
		q := sample.as_map()
		room := str_field(q, 'room')
		page := search(root, 'demo', str_field(q, 'query'), room, field(q, 'before').int(),
			field(q, 'limit').int())!.as_map()
		if room != '' { assert field(page, 'indexedThrough').int() == field(q, 'indexedThrough').int(), 'Cursor ${i}' }
		assert field(page, 'more') == field(q, 'more'), 'Truncation ${i}'
		expected := field(q, 'hits').as_array()
		actual := field(page, 'hits').as_array()
		assert actual.len == expected.len, 'Count ${i}'
		for j, hit in actual {
			for key in ['id', 'revision', 'role', 'snippet'] {
				assert field(hit.as_map(), key) == field(expected[j].as_map(), key), 'Query ${i}, match ${j}, ${key}'
			}
		}
	}
}

// Optional matched-corpus comparison launched by vroom-search-conformance.mjs.
// Seed time is excluded. The cold search includes a full index rebuild.
// Each warm search includes cursor checks and re-reading the original hits.
fn test_pinned_search_workload() ! {
	path := os.getenv('HASHISH_SEARCH_WORKLOAD')
	if path == '' { return }
	sample := parse_json(os.read_file(path)!)!.as_map()
	root := os.join_path(os.temp_dir(), 'search-workload-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	rows := field(sample, 'rows').as_array()
	for index, room in field(sample, 'sessions').as_array() {
		seed_reference_room(root, room.str(), rows[index].as_array())!
	}
	mut timer := time.new_stopwatch()
	first := search(root, 'demo', 'dispatch handoff', '', 0, 36)!
	cold := timer.elapsed().nanoseconds()
	assert field(first.as_map(), 'hits').as_array().len == 36
	mut runs := []json2.Any{}
	for input in field(sample, 'queries').as_array() {
		args := input.as_map()
		query := str_field(args, 'query')
		room := str_field(args, 'room')
		before := field(args, 'before').int()
		limit := field(args, 'limit').int()
		mut samples := []json2.Any{}
		mut reference := []json2.Any{}
		for i in 0 .. 55 {
			timer.restart()
			answer := search(root, 'demo', query, room, before, limit)!
			ns := timer.elapsed().nanoseconds()
			if i >= 5 { samples << json2.Any(ns) }
			current := field(answer.as_map(), 'hits').as_array()
			if i == 0 { reference = current.clone() } else { assert reference == current }
		}
		runs << json2.Any({
			'ns': json2.Any(samples)
			'hits': reference
		})
	}
	mut db := storage.private_sqlite_reader(root, database('demo'))!
	defer { db.close() }
	println(encode(json2.Any({
		'coldNs': json2.Any(cold)
		'sqlite': db.query('SELECT sqlite_version()', [])![0][0]
		'indexBytes': os.file_size(storage.private_sqlite_path(root, database('demo'))!)
		'runs': runs
	})))
}

fn test_rebuilt_branch_with_identical_last_entry_replaces_earlier_hits() ! {
	root := os.join_path(os.temp_dir(), 'search-restore-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	room := rand.uuid_v4()
	for word in ['stale', 'restored'] {
		seed_reference_room(root, room, [
			json2.Any({'entry': json2.Any(2), 'role': 'user', 'text': word, 'at': '2026-01-01T12:00:00.000Z'}),
			json2.Any({'entry': json2.Any(3), 'role': 'user', 'text': 'common tail', 'at': '2026-01-01T12:01:00.000Z'}),
		])!
		assert field(search(root, 'demo', word, room, 0, 5)!.as_map(), 'hits').as_array().len == 1
		if word == 'stale' {
			// Leave the index in place while restoring another source.
			os.rm(storage.private_sqlite_path(root, chord.database)!)!
		}
	}
	assert field(search(root, 'demo', 'stale', '', 0, 5)!.as_map(), 'hits').as_array().len == 0
}
