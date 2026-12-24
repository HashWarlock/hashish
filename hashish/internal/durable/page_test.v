module durable

import hashish.internal.chord
import hashish.internal.model { encode, field, parse_json, sha, str_field }
import json2
import os
import rand

fn page_actor() string {
	return 'reader@' + sha('page fixture')
}

fn page_edit(root string, id string, revision int, action string, fields map[string]json2.Any) ! {
	mut args := fields.clone()
	args['action'] = action
	args['requestId'] = rand.uuid_v4()
	args['id'] = id
	args['revision'] = revision
	apply(root, 'shop', page_actor(), args)!
}

fn page_room(root string, source string, revision int) !string {
	id := rand.uuid_v4()
	mut fields := {'title': json2.Any('Room')}
	if source != '' {
		fields['sourceId'] = source
		fields['sourceRevision'] = revision
	}
	page_edit(root, id, 0, if source == '' { 'create' } else { 'fork' }, fields)!
	return id
}

fn test_transcript_pages_match_pinned_roam_over_durable_memory_storage() ! {
	root := os.join_path(os.temp_dir(), 'page-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	fixture := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-page.json').to_string())!.as_map()
	mut ids := map[string]string{}
	mut totals := map[string]int{}
	mut heads := map[string]int{}
	for room in field(fixture, 'rooms').as_array() {
		spec := room.as_map()
		name := str_field(spec, 'name')
		parent := str_field(spec, 'parent')
		count := field(spec, 'count').int()
		cutoff := field(spec, 'at').int()
		// Vroom has a create or fork commit before its first user message.
		id := page_room(root, ids[parent], cutoff + 1)!
		ids[name] = id
		heads[name] = count + 1
		totals[name] = count + if parent == '' { 0 } else {
			totals[parent] - (heads[parent] - 1) + cutoff
		}
		for i in 1 .. count + 1 {
			page_edit(root, id, i, 'message', {
				'message': json2.Any(name + ' ' + i.str() + ' 🚦')
			})!
		}
	}
	cases := field(fixture, 'cases').as_array()
	assert cases.len == 39
	for item in cases {
		expected := item.as_map()
		name := str_field(expected, 'room')
		query := field(expected, 'query').as_map()
		result := transcript_page(root, 'shop', ids[name], query)!.as_map()
		assert result.len == 6 && str_field(result, 'id') == ids[name] && str_field(result, 'product') == 'shop'
		assert field(result, 'revision').int() == heads[name] && field(result, 'total').int() == totals[name]
		assert field(result, 'more') == field(expected, 'more')
		actual := field(result, 'items').as_array()
		rows := field(expected, 'items').as_array()
		assert actual.len == rows.len
		for i, row in rows {
			from := str_field(row.as_map(), 'source')
			revision := field(row.as_map(), 'revision').int()
			record := actual[i].as_map()
			assert record.len == 5 && field(record, 'id').int() == field(row.as_map(), 'id').int()
			assert str_field(record, 'sourceId') == ids[from] && field(record, 'revision').int() == revision + 1
			assert str_field(record, 'role') == 'user'
			assert str_field(record, 'message') == from + ' ' + revision.str() + ' 🚦'
		}
	}
	invalid := field(fixture, 'invalid').as_array()
	assert invalid.len == 15
	for query in invalid {
		if _ := transcript_page(root, 'shop', ids['root'], query.as_map()) {
			assert false, 'Accepted invalid transcript query ' + encode(query)
		}
	}
}

fn test_historical_page_uses_original_branch_cutoffs_and_skips_nonmessages() ! {
	root := os.join_path(os.temp_dir(), 'page-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	parent := page_room(root, '', 0)!
	page_edit(root, parent, 1, 'message', {'message': json2.Any('Before')})!
	page_edit(root, parent, 2, 'rename', {'title': json2.Any('Later')})!
	page_edit(root, parent, 3, 'message', {'message': json2.Any('Next')})!
	page_edit(root, parent, 4, 'reset', {})!
	page_edit(root, parent, 5, 'message', {'message': json2.Any('Replacement')})!
	child := page_room(root, parent, 4)!
	page_edit(root, child, 1, 'message', {'message': json2.Any('Child')})!
	id := page_room(root, child, 2)!
	page_edit(root, child, 2, 'reset', {})!
	page_edit(root, child, 3, 'message', {'message': json2.Any('First after reset')})!
	actor := page_actor()
	task := rand.uuid_v4()
	generate(root, 'shop', actor, {
		'id':            json2.Any(id)
		'action':        json2.Any('generate')
		'requestId':     json2.Any(task)
		'revision':      json2.Any(1)
		'provider':      json2.Any('local')
		'contextDigest': json2.Any(sha('packet'))
		'policyDigest':  json2.Any(sha('policy'))
		'prompt':        json2.Any('Why?')
	})!
	lease := str_field(claim(root, 'shop', actor, id, task)!.as_map(), 'lease')
	preview(root, 'shop', actor, id, task, lease, 'local', 'Draft')!
	respond(root, 'shop', actor, id, task, lease, {
		'text':         json2.Any('Draft accepted.')
		'model':        json2.Any('local')
		'inputTokens':  json2.Any(2)
		'outputTokens': json2.Any(4)
	})!
	query := {'limit': json2.Any(100)}
	current := transcript_page(root, 'shop', id, query)!
	assert !encode(current).contains(actor) && !encode(current).contains(task) && !encode(current).contains(lease)
	rows := field(current.as_map(), 'items').as_array()
	assert rows.map(str_field(it.as_map(), 'sourceId')) == [parent, parent, child, id, id]
	assert rows.map(field(it.as_map(), 'id').int()) == [1, 2, 3, 4, 5]
	assert rows.map(field(it.as_map(), 'revision').int()) == [2, 4, 2, 2, 5]
	assert rows.map(str_field(it.as_map(), 'role')) == ['user', 'user', 'user', 'user', 'assistant']
	assert rows.map(str_field(it.as_map(), 'message')) == ['Before', 'Next', 'Child', 'Why?', 'Draft accepted.']
	exported := export_transcript(root, 'shop', id, 5)!
	page_edit(root, id, 5, 'reset', {})!
	// Export stays on the original cut even after resets of all three rooms.
	assert export_transcript(root, 'shop', id, 5)! == exported
	assert exported.as_map().len == 6
	assert str_field(exported.as_map(), 'id') == id
	assert str_field(exported.as_map(), 'product') == 'shop'
	assert field(exported.as_map(), 'revision').int() == 5
	assert field(exported.as_map(), 'entries').int() == 5
	assert str_field(exported.as_map(), 'format') == portable_format
	bytes := str_field(exported.as_map(), 'jsonl')
	for private in [parent, child, id, 'shop', 'Room', 'Later', actor, task, lease, 'local',
		sha('packet'), sha('policy'), 'preview', 'Replacement', 'First after reset',
		'requestId', 'createdAt', 'inputTokens', 'outputTokens'] {
		assert !bytes.contains(private), 'Private room data in portable transcript'
	}
	assert_page_export(bytes, ['Before', 'Next', 'Child', 'Why?', 'Draft accepted.'], 1)!
	// A cut at the preview contains the user prompt but no assistant response.
	pending := export_transcript(root, 'shop', id, 4)!.as_map()
	assert !str_field(pending, 'jsonl').contains('Draft')
	assert_page_export(str_field(pending, 'jsonl'), ['Before', 'Next', 'Child', 'Why?'], 0)!
	empty := export_transcript(root, 'shop', id, 6)!.as_map()
	assert_page_export(str_field(empty, 'jsonl'), []string{}, 0)!
	history := transcript_page(root, 'shop', id, {'limit': json2.Any(100), 'atRevision': json2.Any(5)})!
	assert history == current
	before := transcript_page(root, 'shop', id, {
		'limit':      json2.Any(2)
		'atRevision': json2.Any(4)
	})!.as_map()
	assert field(before, 'revision').int() == 4 && field(before, 'total').int() == 4
	assert field(before, 'items').as_array() == rows[2..4] && field(before, 'more').bool()
	reset := transcript_page(root, 'shop', id, query)!.as_map()
	assert field(reset, 'total').int() == 0 && field(reset, 'items').as_array().len == 0
	after := field(transcript_page(root, 'shop', child, query)!.as_map(), 'items').as_array()
	assert after.len == 1 && field(after[0].as_map(), 'id').int() == 1
	assert str_field(after[0].as_map(), 'message') == 'First after reset'
	if _ := transcript_page(root, 'elsewhere', id, query) { assert false }
	if _ := transcript_page(root, 'shop', 'invalid', query) { assert false }
	if _ := transcript_page(root, 'shop', rand.uuid_v4(), query) { assert false }
	for invalid in ['{"limit":1,"atRevision":0}', '{"limit":1,"atRevision":7}',
		'{"limit":1,"atRevision":1.5}', '{"limit":1,"atRevision":null}',
		'{"limit":1,"atRevision":"5"}', '{"limit":1,"minEntry":2147483648}',
		'{"limit":1,"maxEntry":-1}', '{"limit":4294967297}', '{"limit":1,"id":"bad"}'] {
		if _ := transcript_page(root, 'shop', id, parse_json(invalid)!.as_map()) { assert false, invalid }
	}
}

// Check the on-disk payload separately from the text-free inspection result.
// These cases have only user messages or one final assistant response.
fn assert_page_export(bytes string, messages []string, assistants int) ! {
	inspection := inspect_transcript(bytes)!.as_map()
	assert inspection.len == 8
	assert str_field(inspection, 'format') == portable_format
	assert field(inspection, 'complete').bool()
	assert field(inspection, 'expected').int() == messages.len
	assert field(inspection, 'entries').int() == messages.len
	assert field(inspection, 'userMessages').int() == messages.len - assistants
	assert field(inspection, 'assistantMessages').int() == assistants
	assert field(inspection, 'completeBytes').int() == bytes.len
	assert field(inspection, 'trailingBytes').int() == 0
	assert bytes.ends_with('\n')
	lines := bytes.split_into_lines()
	assert lines.len == messages.len + 1
	for i, message in messages {
		record := jsonl_marker(lines[i + 1])!
		assert field(record, 'seq').int() == i + 2
		write := field(record, 'writes').as_array()[0].as_map()
		entry := field(write, 'value').as_map()
		assert field(entry, 'id').int() == i + 3 && field(entry, 'conversationId').int() == 1
		assert str_field(entry, 'kind') == 'vroom.message'
		data := field(entry, 'data').as_map()
		assert data.len == 2 && str_field(data, 'text') == message
		assert str_field(data, 'role') == if i < messages.len - assistants {
			'user'
		} else {
			'assistant'
		}
	}
}

fn test_continuation_is_one_historical_user_message_across_resets_and_forks() ! {
	root := os.join_path(os.temp_dir(), 'page-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := page_room(root, '', 0)!
	note := 'Continue with the Friday release.\nCheck café orders 📦.'
	page_edit(root, id, 1, 'message', {'message': json2.Any('Earlier discussion')})!
	page_edit(root, id, 2, 'reset', {'message': json2.Any(note)})!
	page_edit(root, id, 3, 'message', {'message': json2.Any('Next step')})!
	page_edit(root, id, 4, 'reset', {})!
	assert reference_text(root, 'shop', id, 'entry', 3)! == note
	if _ := reference_text(root, 'shop', id, 'entry', 5) { assert false }
	for rev, expected in {
		'2': ['Earlier discussion']
		'3': [note]
		'4': [note, 'Next step']
		'5': []string{}
	} {
		cut := rev.int()
		child := page_room(root, id, cut)!
		forked := read(root, 'shop', child)!.as_map()
		active := read_context(root, 'shop', child, 32768)!.as_map()
		old := read_context_at(root, 'shop', id, cut, 32768)!.as_map()
		for view in [forked, active, old] {
			assert field(view, 'messageCount').int() == expected.len
			assert field(view, 'entries').as_array().filter('message' in it.as_map()).map(str_field(it.as_map(),
				'message')) == expected
		}
		bytes := str_field(export_transcript(root, 'shop', id, cut)!.as_map(), 'jsonl')
		assert_page_export(bytes, expected, 0)!
		assert str_field(export_transcript(root, 'shop', child, 1)!.as_map(), 'jsonl') == bytes
		if cut !in [3, 4] { continue }
		first := transcript_page(root, 'shop', child, {
			'limit': json2.Any(1)
			'order': json2.Any('ascending')
		})!.as_map()
		assert field(first, 'more').bool() == (cut == 4)
		row := field(first, 'items').as_array()[0].as_map()
		assert field(row, 'id').int() == 1 && field(row, 'revision').int() == 3
		assert str_field(row, 'sourceId') == id && str_field(row, 'role') == 'user'
		assert str_field(row, 'message') == note
		page_edit(root, child, 1, 'reset', {'message': json2.Any('Child only')})!
		grandchild := page_room(root, child, 2)!
		assert_page_export(str_field(export_transcript(root, 'shop', grandchild, 1)!.as_map(),
			'jsonl'), ['Child only'], 0)!
	}
}

fn test_continuation_index_cannot_be_redirected_to_another_message() ! {
	root := os.join_path(os.temp_dir(), 'page-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := page_room(root, '', 0)!
	page_edit(root, id, 1, 'message', {'message': json2.Any('Previous')})!
	page_edit(root, id, 2, 'reset', {'message': json2.Any('Continuation')})!
	page_edit(root, id, 3, 'message', {'message': json2.Any('Later')})!
	for offset, pointer in [2, 4] {
		mut summary := checked_summary(chord.select_docs(root, 'shop', id, ['summary'])!, 'shop')!
		summary['revision'] = 5 + offset
		chord.commit(root, 'shop', id, 4 + offset, rand.uuid_v4(), sha(pointer.str()), {
			'summary':   json2.Any(summary)
			'message-1': json2.Any(pointer)
		}, [])!
		if _ := transcript_page(root, 'shop', id, {
			'limit': json2.Any(1)
			'order': json2.Any('ascending')
		}) { assert false, 'An unrelated message replaced the continuation' }
		if _ := read_context(root, 'shop', id, 32768) { assert false }
		if _ := export_transcript(root, 'shop', id, 5 + offset) { assert false }
	}
}

fn test_transcript_export_requires_existing_product_room_and_explicit_cut() ! {
	root := os.join_path(os.temp_dir(), 'page-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := page_room(root, '', 0)!
	empty := export_transcript(root, 'shop', id, 1)!.as_map()
	assert_page_export(str_field(empty, 'jsonl'), []string{}, 0)!
	for revision in [-1, 0, 2] {
		if _ := export_transcript(root, 'shop', id, revision) {
			assert false
		}
	}
	if _ := export_transcript(root, 'elsewhere', id, 1) {
		assert false
	}
	if _ := export_transcript(root, '../shop', id, 1) {
		assert false
	}
	if _ := export_transcript(root, 'shop', 'invalid', 1) {
		assert false
	}
	if _ := export_transcript(root, 'shop', rand.uuid_v4(), 1) {
		assert false
	}
}

fn test_transcript_export_across_page_boundary_validates_cut_and_source_order() ! {
	root := os.join_path(os.temp_dir(), 'page-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := page_room(root, '', 0)!
	mut messages := []string{}
	for i in 1 .. 103 {
		text := 'Message ${i}\n🚦'
		page_edit(root, id, i, 'message', {
			'message': json2.Any(text)
		})!
		messages << text
	}
	for count in [100, 101, 102] {
		cut := export_transcript(root, 'shop', id, count + 1)!.as_map()
		assert_page_export(str_field(cut, 'jsonl'), messages[..count], 0)!
	}
	// The first message on the next page may have a lower revision only if
	// the source changes, as it does here at the fork.
	child := page_room(root, id, 101)!
	page_edit(root, child, 1, 'message', {
		'message': json2.Any(messages[100])
	})!
	fork := export_transcript(root, 'shop', child, 2)!.as_map()
	direct := export_transcript(root, 'shop', id, 102)!.as_map()
	assert str_field(fork, 'jsonl') == str_field(direct, 'jsonl')
	// Reuse message 100's revision for message 101, leaving both individual
	// pages internally ordered. Only a cross-page check catches this.
	mut summary := checked_summary(chord.select_docs(root, 'shop', id, ['summary'])!, 'shop')!
	summary['revision'] = 104
	chord.commit(root, 'shop', id, 103, rand.uuid_v4(), sha('duplicate-ordinal'), {
		'summary':     json2.Any(summary)
		'message-101': json2.Any(101)
	}, [])!
	second := transcript_page(root, 'shop', id, {
		'limit':    json2.Any(100)
		'minEntry': json2.Any(101)
		'order':    json2.Any('ascending')
	})!.as_map()
	assert field(second, 'items').as_array().map(field(it.as_map(), 'revision').int()) == [
		101,
		103,
	]
	if _ := export_transcript(root, 'shop', id, 104) {
		assert false, 'Accepted a repeated message across the export page boundary'
	}
	previous := export_transcript(root, 'shop', id, 103)!.as_map()
	assert_page_export(str_field(previous, 'jsonl'), messages, 0)!
}

fn test_transcript_fetches_only_selected_ordinals_and_rejects_bad_index_targets() ! {
	root := os.join_path(os.temp_dir(), 'page-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := page_room(root, '', 0)!
	page_edit(root, id, 1, 'message', {'message': json2.Any('Older')})!
	page_edit(root, id, 2, 'message', {'message': json2.Any('Latest')})!
	// Damage an earlier index without changing the current summary count.
	// The newest page should never load, follow or emit this bad pointer.
	snapshot := chord.select_docs(root, 'shop', id, ['summary'])!
	mut summary := checked_summary(snapshot, 'shop')!
	summary['revision'] = 4
	chord.commit(root, 'shop', id, 3, rand.uuid_v4(), sha('bad-index'), {
		'summary':   json2.Any(summary)
		'message-1': json2.Any(1)
	}, [])!
	latest := transcript_page(root, 'shop', id, {'limit': json2.Any(1)})!.as_map()
	assert field(latest, 'more').bool() && field(latest, 'total').int() == 2
	assert str_field(field(latest, 'items').as_array()[0].as_map(), 'message') == 'Latest'
	if _ := transcript_page(root, 'shop', id, {
		'limit': json2.Any(1)
		'order': json2.Any('ascending')
	}) { assert false, 'A create event was projected as a message' }
}
