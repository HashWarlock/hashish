module durable

import hashish.internal.model { field, parse_json, sha, str_field }
import json2
import os
import rand
import time

// Pi entry IDs share an allocator with other records. The reference maps
// those IDs to the Vroom revision that committed the corresponding action.
fn check_idle_reset_view(root string, id string, step map[string]json2.Any, historical bool) ! {
	revision := field(step, 'revision').int()
	expected := field(step, 'result').as_map()
	messages := field(expected, 'messages').as_array()
	mut query := {
		'limit': json2.Any(100)
		'order': json2.Any('ascending')
	}
	if historical { query['atRevision'] = revision }
	view := if historical {
		read_context_at(root, 'shop', id, revision, 32768)!.as_map()
	} else {
		read_context(root, 'shop', id, 32768)!.as_map()
	}
	assert field(view, 'revision').int() == revision
	assert field(view, 'resetRevision').int() == field(expected, 'resetRevision').int()
	assert field(view, 'messageCount').int() == messages.len
	assert field(view, 'omittedEntries').int() == 0
	entries := field(view, 'entries').as_array()
	assert entries.len == messages.len
	page := transcript_page(root, 'shop', id, query)!.as_map()
	assert field(page, 'revision').int() == revision
	assert field(page, 'total').int() == messages.len
	assert !field(page, 'more').bool()
	items := field(page, 'items').as_array()
	assert items.len == messages.len
	for i, value in messages {
		want := value.as_map()
		entry := entries[i].as_map()
		item := items[i].as_map()
		assert str_field(entry, 'action') == str_field(want, 'action')
		assert field(entry, 'revision').int() == field(want, 'revision').int()
		assert str_field(entry, 'message') == str_field(want, 'message')
		assert field(item, 'id').int() == i + 1
		assert field(item, 'revision').int() == field(want, 'revision').int()
		assert str_field(item, 'sourceId') == id
		assert str_field(item, 'role') == str_field(want, 'role')
		assert str_field(item, 'message') == str_field(want, 'message')
	}
}

fn test_idle_resets_match_pi_live_and_historical_contexts() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-idle-reset.json').to_string()
	fixture := parse_json(raw)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	scenarios := field(fixture, 'scenarios').as_array()
	assert scenarios.len == 3
	root := os.join_path(os.temp_dir(), 'idle-reset-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'reviewer@' + sha('reviewer')
	mut views := 0
	mut clear := 0
	mut handoff := 0
	for example in scenarios {
		id := rand.uuid_v4()
		apply(root, 'shop', actor, {
			'id': json2.Any(id)
			'action': 'create'
			'title': 'Reset comparison'
			'requestId': rand.uuid_v4()
			'revision': 0
		})!
		steps := field(example.as_map(), 'steps').as_array()
		for i, raw_step in steps {
			step := raw_step.as_map()
			mut args := field(step, 'input').as_map().clone()
			if str_field(args, 'action') == 'reset' {
				if 'message' in args { handoff++ } else { clear++ }
			}
			args['id'] = id
			args['revision'] = i + 1
			args['requestId'] = rand.uuid_v4()
			receipt := apply(root, 'shop', actor, args)!.as_map()
			assert field(receipt, 'revision').int() == field(step, 'revision').int()
			check_idle_reset_view(root, id, step, false)!
			views++
		}
		for step in steps {
			check_idle_reset_view(root, id, step.as_map(), true)!
		}
	}
	assert views == 14 && clear == 5 && handoff == 4
}

// Include SQLite commit and reconstruction of the new context. Validate
// the note, its ordinal boundary and the retry receipt outside the timer.
fn test_idle_reset_commit_and_read_benchmark() ! {
	if os.getenv('HASHISH_RESET_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'reset-bench-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'reviewer@' + sha('reviewer')
	id := rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id': json2.Any(id)
		'action': 'create'
		'title': 'Review'
		'requestId': rand.uuid_v4()
		'revision': 0
	})!
	mut ns := []i64{cap: 100}
	for i in 0 .. 110 {
		note := 'Decision ' + i.str() + ' · Confirm the delivery window with Operations.'
		args := {
			'id': json2.Any(id)
			'action': 'reset'
			'message': note
			'requestId': rand.uuid_v4()
			'revision': i + 1
		}
		timer := time.new_stopwatch()
		receipt := apply(root, 'shop', actor, args)!
		view := read_context(root, 'shop', id, 32768)!.as_map()
		elapsed := timer.elapsed().nanoseconds()
		entries := field(view, 'entries').as_array()
		if field(receipt.as_map(), 'revision').int() != i + 2
			|| field(view, 'resetRevision').int() != i + 2
			|| field(view, 'messageCount').int() != 1 || entries.len != 1
			|| str_field(entries[0].as_map(), 'message') != note
			|| apply(root, 'shop', actor, args)! != receipt {
			return error('Inconsistent continuation')
		}
		if i >= 10 { ns << elapsed }
	}
	mut ranked := ns.clone()
	ranked.sort()
	println(json2.encode({
		'warmup': json2.Any(10)
		'samples': 100
		'lastRevision': 111
		'ns': json2.Any(ns.map(json2.Any(it)))
		'p50Ns': ranked[49]
		'p95Ns': ranked[94]
		'p99Ns': ranked[98]
	}))
}
