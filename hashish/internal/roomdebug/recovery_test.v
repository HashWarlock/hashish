module roomdebug

import hashish.internal.durable
import hashish.internal.model { encode, field, parse_json, str_field }
import json2
import os
import rand
import time

@[heap]
struct InfoGrants {
mut:
	denied     string
	configure  bool = true
	block_read bool
	checks     int
	withdraw   int
	hide_at    int
	panel      ?&EntryPanel
	timeline   ?&Timeline
}

fn (mut g InfoGrants) permits(action string, id string) bool {
	if action == 'read' && g.block_read { return false }
	if action != 'configure' { return true }
	if mut t := g.timeline { t.close() }
	g.checks++
	if g.checks == g.withdraw { g.configure = false }
	if g.checks == g.hide_at {
		if mut panel := g.panel { panel.hide() }
	}
	return g.configure && id != g.denied
}

fn info_test_path() !string {
	root := os.join_path(os.temp_dir(), 'vroom-disclosure-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn test_only_explicit_live_access_can_disclose_an_entry() ! {
	root := info_test_path()!
	defer { os.rmdir_all(root) or {} }
	mut g := &InfoGrants{}
	host := durable.ConversationHost{
		authorize: fn [mut g] (op string, key string) bool {
			return g.permits(op, key)
		}
	}
	s := durable.open_conversations(root, 'recovery', 'create', 'demo', host)!
	defer { s.close() }
	room := s.root(durable.ConversationOptions{
		agent: {
			'instructions': json2.Any('Original')
		}
	})!
	first := s.append(room, 'First')!
	reader := open(s, room)!
	mut timeline := reader.timeline()
	assert !field(timeline.refresh()!.as_map(), 'more').bool()
	g.timeline = timeline
	if _ := timeline.refresh() {
		assert false
	}
	g.timeline = none
	assert timeline.closed && timeline.history.rows.len == 0
	mut current := reader.timeline()
	assert field(current.refresh()!.as_map(), 'trace') == reader.trace(0, 200)!
	mut panel := reader.panel()
	g.panel = panel
	if _ := panel.show() {
		assert false
	}
	panel.select_entry(first)!
	assert !panel.shown
	g.checks = 0
	g.hide_at = 1
	if _ := panel.show() {
		assert false
	}
	assert !panel.shown && g.checks == 1
	g.checks = 0
	g.hide_at = 3
	if _ := panel.show() {
		assert false
	}
	assert !panel.shown && g.checks >= 3
	g.hide_at = 0
	assert field(panel.show()!.as_map(), 'id').i64() == first
	panel.hide()
	assert !panel.shown
	assert field(reader.entry(first)!.as_map(), 'id').i64() == first
	g.checks = 0
	g.withdraw = 2
	if _ := reader.steps(0, 20) {
		assert false
	}
	assert !g.configure
	if _ := current.refresh() {
		assert false
	}
	assert current.history.rows.len == 0
	g.withdraw = 0
	if _ := open(s, room) {
		assert false
	}
	if _ := panel.show() {
		assert false
	}
	if _ := reader.trace(0, 20) {
		assert false
	}
	if _ := reader.conversation() {
		assert false
	}
	if _ := reader.inspect() {
		assert false
	}
	if _ := reader.tasks() {
		assert false
	}
	if _ := reader.overview() {
		assert false
	}
	if _ := reader.entry(first) {
		assert false
	}
	// A reader still has the ordinary transcript permission.
	assert field(s.context(room)!.as_map(), 'entries').as_array().len == 1
	g.configure = true
	g.block_read = true
	if _ := reader.steps(0, 20) {
		assert false
	}
	g.block_read = false
	branch := s.fork(room, first, durable.ConversationOptions{})!
	last := s.append(room, 'After branch')!
	child := open(s, branch)!
	assert field(child.entry(first)!.as_map(), 'id').i64() == first
	if _ := child.entry(last) {
		assert false
	}
	g.denied = room.str()
	if _ := open(s, branch) {
		assert false
	}
	if _ := child.entry(first) {
		assert false
	}
	if _ := child.steps(0, 5) {
		assert false
	}
	if _ := child.conversation() {
		assert false
	}
	g.denied = ''
	assert reader.active()
	original := reader.trace(0, 200)!
	s.close()
	if _ := panel.show() {
		assert false
	}
	if _ := child.entry(first) {
		assert false
	}
	assert !reader.active()
	next := durable.open_conversations(root, 'recovery', 'write', 'demo', host)!
	defer { next.close() }
	assert !reader.active()
	assert open(next, room)!.trace(0, 200)! == original
	g.denied = room.str()
	if _ := open(next, room) {
		assert false
	}
	println('PASS Hide during access and fetch, revoked grants, fork boundary, denied ancestor and restart')
}

fn test_chromium_events_and_marker_text() ! {
	d := parse_json($embed_file('testdata/pi-session-info.json').to_string())!.as_map()
	pages := list(d, 'page')!
	assert pages.len == 2
	root := info_test_path()!
	defer { os.rmdir_all(root) or {} }
	s := durable.open_conversations(root, 'ui', 'create', 'demo', durable.ConversationHost{
		authorize: fn (_ string, _ string) bool { return true }
	})!
	defer { s.close() }
	room := s.root(durable.ConversationOptions{})!
	s.append(room, 'Introduction')!
	id := s.append(room, 'Selected call')!
	mut p := open(s, room)!.panel()
	mut answer := json2.Any(json2.null)
	mut calls := 0
	mut events := []string{}
	for e in list(pages[0].as_map(), 'events')! {
		row := e.as_map()
		kind := str_field(row, 'event')
		events << kind
		if kind != 'text' {
			assert field(row, 'expanded').bool() == p.shown
		}
		match kind {
			'select' {
				p.select_entry(id)!
				assert calls == 0 && !p.shown
			}
			'show' {
				record := p.show()!.as_map()
				calls++
				answer = {
					'entry': field(record, 'id')
				}
				assert p.shown && id == 9
			}
			'text' {
				assert calls == 1 && p.shown
				assert encode(answer) == encode(parse_json(str_field(row, 'value'))!)
			}
			'hide' {
				p.hide()
				assert !p.shown && !field(row, 'visible').bool()
			}
			else {
				assert false
			}
		}
	}
	assert events == ['select', 'show', 'text', 'hide'] && calls == 1
	label := str_field(list(pages[1].as_map(), 'events')![0].as_map(), 'value')
	mut matched := false
	for row in list(d, 'steps')! {
		step := step_of(parse_json(str_field(row.as_map(), 'input'))!)!.as_map()
		if field(step, 'entry').i64() != 5 { continue }
		assert prompt_change(list(step, 'messages')![0])! == label
		matched = true
	}
	assert matched
	println('PASS original Chromium select, Show entry, Hide entry and prompt change observations')
}

fn test_refresh_larger_than_two_pages() ! {
	root := info_test_path()!
	defer { os.rmdir_all(root) or {} }
	host := durable.ConversationHost{ authorize: fn (_ string, _ string) bool { return true } }
	s := durable.open_conversations(root, 'pages', 'create', 'tester', host)!
	s.root(durable.ConversationOptions{})!
	s.close()
	store := durable.open_chord_store(root, 'pages', 'write', 'tester')!
	mut batches := []json2.Any{}
	for block in 0 .. 5 {
		mut writes := []json2.Any{}
		for i in 0 .. 90 {
			n := 100 + block * 90 + i
			message := {
				'role':      json2.Any('user')
				'timestamp': n
				'content':   'Q' + n.str()
			}
			value := {
				'id':             json2.Any(n)
				'conversationId': 1
				'kind':           'pi.user'
				'model':          [json2.Any(message)]
			}
			writes << json2.Any({
				'type':  json2.Any('entry')
				'value': value
			})
		}
		batches << json2.Any(writes)
	}
	result := store.commit(encode({
		'expectedSequence': field(store.status()!.as_map(), 'lastSequence')
		'batches':          batches
	}), fn (_ int, _ i64) {})!
	store.close()
	assert !result.refused && result.receipts.len == 5
	session := durable.open_conversations(root, 'pages', 'write', 'tester', host)!
	defer { session.close() }
	reader := open(session, 1)!
	fixture := parse_json($embed_file('testdata/pi-session-info.json').to_string())!.as_map()
	queries := list(fixture, 'pages')!
	assert queries.len == 4
	for query in queries {
		row := query.as_map()
		page := reader.newest_since(field(row, 'after').i64())!.as_map()
		assert field(page, 'more').bool() == field(row, 'more').bool()
		assert list(page, 'steps')!.map(field(it.as_map(), 'entry').i64()) == list(row, 'entries')!.map(it.i64())
	}
	earlier := reader.steps(350, 200)!.as_map()
	assert field(list(earlier, 'steps')![0].as_map(), 'entry').i64() == 150
	assert field(list(earlier, 'steps')!.last().as_map(), 'entry').i64() == 349
	println('PASS 450 committed entries with overlapping, exclusive and multi-page refreshes')
	for n in [20, 200] {
		mut page_us := []i64{}
		mut trace_us := []i64{}
		for i in 0 .. 35 {
			mut sw := time.new_stopwatch()
			page := reader.steps(0, n)!
			a := sw.elapsed().microseconds()
			sw.restart()
			trace := reader.trace(0, n)!
			b := sw.elapsed().microseconds()
			assert list(page.as_map(), 'steps')!.len == n
			assert list(trace.as_map(), 'runs')!.len == n
			if i >= 5 {
				page_us << a
				trace_us << b
			}
		}
		println('History ' + n.str() + ' | steps us ' + page_us.str() + ' | trace us ' + trace_us.str())
	}
	mut t := reader.timeline()
	expected := list(fixture, 'timeline')!
	assert expected.len == 5
	for frame in expected {
		event := frame.as_map()
		action := str_field(event, 'action')
		if action == 'append' {
			assert session.append(1, 'Q550')! == 550
		}
		window := if action == 'earlier' { t.earlier()! } else { t.refresh()! }
		record := window.as_map()
		assert field(record, 'more').bool() == field(event, 'more').bool()
		trace := obj(record, 'trace')!
		ids := list(trace, 'runs')!.map(field(it.as_map(), 'entry').i64())
		assert ids == list(event, 'entries')!.map(it.i64())
	}
	if _ := t.earlier() {
		assert false
	}
	t.close()
	assert t.history.rows.len == 0
	if _ := t.refresh() {
		assert false
	}
	println('PASS all IDs and more flags across five timeline states through entry 550, no duplicates')
}
