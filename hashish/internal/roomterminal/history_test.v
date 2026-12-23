module roomterminal

import hashish.internal.durable
import hashish.internal.model { sha, str_field }
import json2
import os
import rand

fn write_history_fixture(root string, room string, revision int, action string,
	fields map[string]json2.Any) ! {
	mut args := fields.clone()
	args['id'] = room
	args['requestId'] = rand.uuid_v4()
	args['revision'] = revision
	args['action'] = action
	durable.apply(root, 'shop', 'reader@' + sha('terminal history'), args)!
}

fn test_terminal_history_uses_frozen_fork_prefix_and_isolates_reused_ordinals() ! {
	root := os.join_path(os.temp_dir(), 'terminal-history-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	parent := rand.uuid_v4()
	room := rand.uuid_v4()
	write_history_fixture(root, parent, 0, 'create', { 'title': json2.Any('Source') })!
	for n in 1 .. 23 {
		write_history_fixture(root, parent, n, 'message', { 'message': json2.Any('Source ' + n.str()) })!
	}
	// Source 22 belongs only to the parent, even though the child also
	// has an entry with that ordinal. The parent now has a different head.
	write_history_fixture(root, parent, 23, 'reset', {})!
	write_history_fixture(root, parent, 24, 'message', { 'message': json2.Any('Parent restarted') })!
	write_history_fixture(root, room, 0, 'fork', {
		'title':          json2.Any('Review')
		'sourceId':       parent
		'sourceRevision': 22
	})!
	write_history_fixture(root, room, 1, 'message', { 'message': json2.Any('Child 22') })!
	mut b := open(room, fn [root] (id string, revision int, last int) !json2.Any {
		mut query := { 'limit': json2.Any(20) }
		if revision > 0 { query['atRevision'] = revision }
		if last > 0 { query['maxEntry'] = last }
		return durable.transcript_page(root, 'shop', id, query)!
	})!
	assert b.last == 22 && b.rows[0].text == 'Source 3' && b.rows.last().text == 'Child 22'
	b.handle('home', 80, 24)!
	assert !b.follows()
	write_history_fixture(root, room, 2, 'reset', {})!
	write_history_fixture(root, room, 3, 'message', { 'message': json2.Any('Child restarted') })!
	b.handle('poll', 80, 24)!
	assert b.revision == 2 && b.rows[b.index].text == 'Source 3'
	b.handle('left', 80, 24)!
	assert b.rows.len == 2 && b.rows[b.index].text == 'Source 2'
	complete := b.history.snapshot()!.items
	assert complete.len == 22
	for i, item in complete {
		assert item.kind == 'entry' && item.entry.id == i + 1
		assert item.entry.fields.len == 1
		message := str_field(item.entry.fields, 'message')
		assert message == if i < 21 { 'Source ' + (i + 1).str() } else { 'Child 22' }
	}
	b.handle('right', 80, 24)!
	assert b.rows[b.index].text == 'Source 3'
	b.handle('r', 80, 24)!
	assert b.follows() && b.revision == 4 && b.adjacent == 0
	restarted := b.history.snapshot()!.items
	assert restarted.len == 1 && restarted[0].entry.id == 1
	assert str_field(restarted[0].entry.fields, 'message') == 'Child restarted'
	assert b.rows[0].text == 'Child restarted'
}
