module roomcontext

import encoding.base64
import hashish.internal.durable
import hashish.internal.model { encode, field, parse_json, sha, str_field }
import hashish.internal.roomplugins
import hashish.internal.roomsearch
import json2
import os
import rand
import time

@[heap]
struct Gate {
mut:
	live      bool   = true
	role      string = 'editor'
	index     bool   = true
	ancestor  string
	nearest   string = 'here'
	invoked   int
	withdraw  int
	requested bool = true
}

fn (mut g Gate) access(q roomplugins.ToolCheck) roomplugins.ToolAccess {
	if q.action == 'invoke' {
		g.invoked++
		if g.invoked == g.withdraw { g.live = false }
	}
	return roomplugins.ToolAccess{ role: g.role, live: g.live, approved: true, nearest: g.nearest }
}

fn private_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-context-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn family(root string, name string, agent bool, mut g Gate) !roomplugins.ToolFamily {
	scope := roomplugins.ToolScope{sha(if agent { name } else { 'person' }), 'billing', name, roomplugins.context_family, 'here', agent}
	return roomplugins.tool_family(root, scope, roomplugins.ToolHost{
		authorize: fn [mut g] (q roomplugins.ToolCheck) roomplugins.ToolAccess {
			return g.access(q)
		}
	})!
}

fn source(root string, name string, mode string, mut g Gate) !durable.ConversationSession {
	return durable.open_conversations(root, name, mode, 'demo', durable.ConversationHost{
		authorize: fn [mut g] (op string, target string) bool {
			return op != 'read' || target != g.ancestor
		}
	})!
}

fn index_host(root string, phase string, mut g Gate) !roomsearch.SessionSearch {
	return roomsearch.open_sessions(root, 'billing', phase,
		fn [mut g] (identity string, product string, name string, room i64, op string) roomsearch.SearchAccess {
			return roomsearch.SearchAccess{
				allowed: op == 'history' && product == 'billing' && identity == sha(name) && room > 0 && g.index
				main:    true
			}
		})!
}

fn payload(value json2.Any) map[string]json2.Any {
	return field(value.as_map(), 'structuredOutput').as_map()
}

fn entry_ids(value json2.Any, key string) []i64 {
	return field(payload(value), key).as_array().map(field(it.as_map(), 'entry').i64())
}

fn test_scoped_history_index_and_restart() ! {
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	mut g := &Gate{}
	name := rand.uuid_v4()
	person := family(root, name, false, mut g)!
	person.make_context([], 2)!
	agent := family(root, name, true, mut g)!
	o := agent.offer()!
	s := source(root, name, 'create', mut g)!
	defer { s.close() }
	room := s.root(durable.ConversationOptions{})!
	first := s.append(room, 'invoice one')!
	second := s.append(room, 'invoice two')!
	child := s.fork(room, second, durable.ConversationOptions{})!
	later := s.append(room, 'invoice private')!
	c := s.append(child, 'invoice child')!
	index := index_host(root, 'startup', mut g)!
	defer { index.close() }
	identity := roomsearch.SearchIdentity{sha(name), 'worker', name}
	w := index.attach(identity, s, room)!
	t := open(o, s, room, w)!
	assert entry_ids(t.search('{"query":"invoice"}')!, 'hits') == [later, second]
	assert entry_ids(t.search('{"query":"invoice","before":' + later.str() + '}')!, 'hits') == [
		second,
		first,
	]
	a := t.read('{"mode":"range","from":1,"limit":1,"to":' + second.str() + '}')!
	assert entry_ids(a, 'entries') == [first]
	next := str_field(payload(a), 'next')
	assert next != ''
	more := '{"mode":"range","cursor":"' + next + '"}'
	assert entry_ids(t.read(more)!, 'entries') == [second]
	if _ := open(o, s, child, w) {
		assert false
	}
	other := index.attach(identity, s, child)!
	fork := open(o, s, child, other)!
	assert entry_ids(fork.search('{"query":"invoice"}')!, 'hits') == [c]
	assert entry_ids(fork.read('{"mode":"range","from":1}')!, 'entries') == [first, second, c]
	items := '{"mode":"items","entries":[' + later.str() + ']}'
	assert !encode(fork.read(items)!).contains('private')
	g.ancestor = room.str()
	if _ := fork.read(more) {
		assert false
	}
	g.ancestor = ''
	g.invoked = 0
	g.withdraw = 3
	if _ := t.read(more) {
		assert false
	}
	assert !g.live
	g.live = true
	g.withdraw = 0
	g.index = false
	if _ := t.search('{"query":"invoice"}') {
		assert false
	}
	assert entry_ids(t.read(more)!, 'entries') == [second]
	g.index = true
	index.close()
	s.close()
	if _ := t.read(more) {
		assert false
	}
	next_source := source(root, name, 'write', mut g)!
	defer { next_source.close() }
	if _ := open(o, next_source, room, w) {
		assert false
	}
	next_index := index_host(root, 'running', mut g)!
	defer { next_index.close() }
	fresh := open(agent.offer()!, next_source, room, next_index.attach(identity, next_source, room)!)!
	assert entry_ids(fresh.read(more)!, 'entries') == [second]
	assert entry_ids(fresh.search('{"query":"invoice"}')!, 'hits') == [later, second]
	person.context_limit(1)!
	assert entry_ids(fresh.search('{"query":"invoice"}')!, 'hits') == [later]
	assert entry_ids(fresh.search('{"query":"invoice","limit":3}')!, 'hits') == [
		later,
		second,
		first,
	]
	offline := open(o, next_source, room, none)!
	assert field(offline.search('{"query":"invoice"}')!.as_map(), 'isError').bool()
	assert entry_ids(offline.read(more)!, 'entries') == [second]
	println('PASS exclusive bounds, fork cutoff, foreign worker, denied ancestor, revocation, index outage and restart')
	mut reads := []i64{}
	mut searches := []i64{}
	for i in 0 .. 35 {
		mut sw := time.new_stopwatch()
		p := fresh.read('{"mode":"range","from":1}')!
		rt := sw.elapsed().microseconds()
		sw.restart()
		h := fresh.search('{"query":"invoice"}')!
		st := sw.elapsed().microseconds()
		assert entry_ids(p, 'entries') == [first, second, later]
		assert entry_ids(h, 'hits') == [later]
		if i >= 5 {
			reads << rt
			searches << st
		}
	}
	println('History us | reads ' + reads.str() + ' | searches ' + searches.str())
}

fn test_invalid_selectors_and_broker_changes() ! {
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	name := rand.uuid_v4()
	mut g := &Gate{}
	person := family(root, name, false, mut g)!
	agent := family(root, name, true, mut g)!
	assert person.make([], roomplugins.ToolLimits{})!.search_limit == 10
	for bad in [-1, 0, 21] {
		if _ := person.context_limit(bad) {
			assert false
		}
	}
	assert person.read()!.search_limit == 10
	o := agent.offer()!
	s := source(root, name, 'create', mut g)!
	defer { s.close() }
	room := s.root(durable.ConversationOptions{})!
	s.append(room, 'invoice')!
	t := open(o, s, room, none)!
	for raw in ['{}', '{"mode":"range"}', '{"mode":"items","entries":[]}',
		'{"mode":"items","entries":[1,2],"around":6}', '{"mode":"range","from":1,"limit":51}',
		'{"mode":"tail","count":21}', '{"mode":"items","entries":[1.2]}',
		'{"mode":"tail","conversation":2}', '{"mode":"range","from":1,"from":3}',
		'{"mode":"range","from":9007199254740992}'] {
		if _ := t.read(raw) {
			assert false
		}
	}
	for cursor in ['bad', '%', 'A'.repeat(2001),
		base64.url_encode_str('{"from":1,"session":"secret"}'), base64.url_encode_str('{"from":0}'),
		base64.url_encode_str('{"from":3,"from":4}')] {
		if _ := t.read('{"mode":"range","cursor":"' + cursor + '"}') {
			assert false
		} else {
			assert !err.msg().contains(cursor)
		}
	}
	for query in ['{}', '{"query":"invoice","limit":0}', '{"query":"x","before":-1}',
		'{"query":"x","conversation":1}'] {
		if _ := t.search(query) {
			assert false
		}
	}
	if _ := t.script('handoff', '{"text":"leak"}') {
		assert false
	}
	g.nearest = 'other'
	if _ := t.read('{"mode":"tail"}') {
		assert false
	}
	g.nearest = 'here'
	if _ := o.context_configure(1) {
		assert false
	}
	g.role = 'admin'
	assert o.context_configure(4)!.search_limit == 4
	assert o.context_switch('manage', false)!.disabled == ['manage']
	if _ := o.context_management('config') {
		assert false
	}
	if _ := o.context_switch('manage', true) {
		assert false
	}
	assert field(payload(t.read('{"mode":"tail"}')!), 'entries').as_array().len == 0
	person.switch_tool('manage', true)!
	assert o.context_management('config')!.search_limit == 4
	person.remove()!
	person.make_context([], 1)!
	if _ := t.read('{"mode":"tail"}') {
		assert false
	}
	if _ := o.context_configure(5) {
		assert false
	}
	assert person.read()!.search_limit == 1
	println('PASS malformed cursor, selector injection, live switch, default, role, nearest and recreation guards')
}

fn test_requested_handoff_only() ! {
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	mut g := &Gate{}
	name := rand.uuid_v4()
	person := family(root, name, false, mut g)!
	person.make_context([], 10)!
	o := family(root, name, true, mut g)!.offer()!
	tool := handoff(o, fn [mut g] () bool { return g.requested })!
	assert tool.handoff && tool.replay_safe
	for value in [json2.Any(json2.null), json2.Any(false), json2.Any(42), json2.Any(''),
		json2.Any(' \t\u2000 \n\ufeff'), json2.Any('x'.repeat(100001))] {
		args := {
			'text': value
		}
		assert !tool.accept(args)
		if _ := tool.execute('call', args) {
			assert false
		} else {
			assert err.msg().len < 256
		}
	}
	max_note := json2.Any({
		'text': json2.Any('x'.repeat(100000))
	})
	assert handoff_note(max_note)!.len == 100000
	assert tool.accept(max_note)
	ok := {
		'text': json2.Any('Continue with the invoice plan.')
	}
	assert field(tool.execute('call', ok)!.as_map(), 'handoff') == ok['text']!
	g.requested = false
	if _ := tool.execute('call', ok) {
		assert false
	}
	g.requested = true
	person.switch_tool('handoff', false)!
	if _ := tool.execute('call', ok) {
		assert false
	}
	println('PASS direct requested handoff, malformed note, script exclusion and live revocation')
}

@[heap]
struct PendingClock {
mut:
	tick       i64
	polls      int
	last_pause int
	cancelled  bool
}

fn test_pending_provider_settles_within_its_budget_or_withholds_the_reply() ! {
	root := private_root()!
	defer { os.rmdir_all(root) or {} }
	mut gate := &Gate{}
	name := rand.uuid_v4()
	editor := family(root, name, false, mut gate)!
	editor.make_context([], 2)!
	agent := family(root, name, true, mut gate)!
	s := source(root, name, 'create', mut gate)!
	defer { s.close() }
	room := s.root(durable.ConversationOptions{})!
	entry := s.append(room, 'invoice one')!
	fork := s.fork(room, entry, durable.ConversationOptions{})!
	index := index_host(root, 'startup', mut gate)!
	defer { index.close() }
	identity := roomsearch.SearchIdentity{sha(name), 'worker', name}
	worker := index.attach(identity, s, room)!
	other := index.attach(identity, s, fork)!
	offer := agent.offer()!
	query := '{"query":"invoice"}'
	local := open(offer, s, room, none)!
	missing := local.search(query)!
	assert field(missing.as_map(), 'isError').bool()
	assert IndexSource{
		lookup:    fn () ?roomsearch.HistoryWorker { return none }
		cancelled: fn () bool { return false }
		now:       fn () i64 { return 4999 }
	}.remaining(0)! == 1
	fixture := parse_json($embed_file('testdata/pi-context-wait.json').to_string())!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(fixture, 'cases').as_array()
	assert cases.len == 5
	mut expected := map[string]json2.Any{}
	for value in cases {
		label := str_field(value.as_map(), 'name')
		assert label !in expected
		expected[label] = value
	}
	mut compared := 0
	for kind in ['ready', 'foreign', 'timeout', 'edge', 'last', 'late', 'cancel', 'revoke', 'rewind',
		'denied'] {
		gate.live = true
		gate.index = kind != 'denied'
		mut outcome := 'refused'
		mut clock := &PendingClock{}
		pending := IndexSource{
			lookup:    fn [worker, other, kind, mut clock] () ?roomsearch.HistoryWorker {
				clock.polls++
				if kind == 'foreign' { return other }
				if kind == 'denied' { return worker }
				if kind in ['edge', 'last'] {
					clock.tick += 4999
					if kind == 'edge' { return worker }
					return none
				}
				if kind == 'timeout' { return none }
				if kind == 'late' {
					clock.tick += 5000
					return worker
				}
				if clock.polls < 2 { return none }
				return worker
			}
			cancelled: fn [clock] () bool { return clock.cancelled }
			now:       fn [clock] () i64 { return clock.tick }
			pause:     fn [mut clock, kind, mut gate] (ms int) {
				assert ms > 0 && ms <= 25
				clock.last_pause = ms
				clock.tick += ms
				if kind == 'cancel' {
					clock.tick = 5000
					clock.cancelled = true
				}
				if kind == 'revoke' { gate.live = false }
				if kind == 'rewind' { clock.tick = -1 }
			}
		}
		tools := Tools{ ...local, pending: pending }
		if answer := tools.script(roomplugins.context_search, query) {
			match kind {
				'ready', 'edge' {
					assert entry_ids(answer, 'hits') == [entry]
					assert clock.polls == if kind == 'ready' { 2 } else { 1 }
					outcome = 'reply'
				}
				'timeout', 'last', 'late' {
					outcome = 'unavailable'
					assert answer == missing
					assert clock.tick == 5000
					assert clock.polls == if kind == 'timeout' { 200 } else { 1 }
					if kind == 'last' {
						assert clock.last_pause == 1
					}
					assert entry_ids(tools.read('{"mode":"range","from":1}')!, 'entries') == [entry]
				}
				else {
					assert false, 'Unexpected reply for ' + kind
				}
			}
		} else {
			assert kind in ['foreign', 'revoke', 'cancel', 'rewind', 'denied'], kind
			assert clock.polls == 1
		}
		if item := expected[kind] {
			row := item.as_map()
			assert field(row, 'deadline').i64() == search_wait_ms
			assert field(row, 'at').i64() == clock.tick
			assert str_field(row, 'outcome') == outcome
			compared++
		}
	}
	assert compared == cases.len
	gate.index = true
	mut invalid := &PendingClock{}
	waiting := open_waiting(offer, s, room, fn [mut invalid] () ?roomsearch.HistoryWorker {
		invalid.polls++
		return none
	}, fn () bool { return true })!
	if _ := waiting.search(query) {
		assert false
	}
	if _ := waiting.search('{"query":"invoice","product":"other"}') {
		assert false
	}
	assert invalid.polls == 0
	println('PASS five pinned deadlines and five native cases including revocation, foreign worker and clock rollback')
}
