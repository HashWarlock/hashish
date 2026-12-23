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
	page_edit(root, id, 5, 'reset', {})!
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
