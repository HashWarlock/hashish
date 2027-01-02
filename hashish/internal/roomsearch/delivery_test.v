module roomsearch

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { encode, field, parse_json, sha }
import hashish.internal.storage
import json2
import os
import rand
import time

struct DeliveryTask {
	ms   int
	fire fn () @[required]
}

struct DeliveryState {
	root    string
	session string
mut:
	revoked bool
	queue   []DeliveryTask
	links   []i64
}

fn delivery_trace(i int) !map[string]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/roomsearch/testdata/pi-search-delivery.json').to_string()
	data := parse_json(raw)!.as_map()
	assert field(data, 'revision').str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(data, 'cases').as_array()
	assert cases.len == 8
	return cases[i].as_map()
}

fn delivery_root() !&DeliveryState {
	root := os.join_path(os.temp_dir(), 'vroom-delivery-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return &DeliveryState{ root: root, session: rand.uuid_v4() }
}

fn (s &DeliveryState) transcript(mode string) !durable.ConversationSession {
	return durable.open_conversations(s.root, s.session, mode, 'demo', durable.ConversationHost{
		authorize: fn (_ string, _ string) bool { return true }
	})!
}

fn (s &DeliveryState) identity() SearchIdentity {
	return SearchIdentity{sha('worker'), 'worker', s.session}
}

fn (mut s DeliveryState) host(phase string) !SessionSearch {
	host := open_sessions(s.root, 'billing', phase, fn [s] (_ string, _ string, _ string, _ i64, op string) SearchAccess {
		return SearchAccess{ allowed: op != 'history' || !s.revoked, main: true }
	})!
	host.schedule_recovery(fn [mut s] (ms int, fire fn ()) {
		s.queue << DeliveryTask{ms, fire}
	})!
	return host
}

fn (mut s DeliveryState) reader(host SessionSearch) !SearchClient {
	c := host.person(SearchIdentity{sha('reader'), 'person', ''})!
	c.register(fn [mut s] (_ string, _ i64, entry i64) ! { s.links << entry })!
	return c
}

fn (s &DeliveryState) sql(statement string) ! {
	mut db := storage.private_sqlite_writer(s.root, history_file('billing'))!
	defer { db.close() }
	db.exec(statement)!
}

const break_root = "CREATE TRIGGER interrupt BEFORE INSERT ON cursors WHEN NEW.room=1 BEGIN SELECT RAISE(ABORT,'private text'); END"

fn test_timer_failure_sibling_commit_and_idle_retirement() ! {
	trace := delivery_trace(4)!
	idle := delivery_trace(5)!
	mut s := delivery_root()!
	defer { os.rmdir_all(s.root) or {} }
	source := s.transcript('create')!
	defer { source.close() }
	room := source.root(durable.ConversationOptions{})!
	second := source.create(durable.ConversationOptions{})!
	host := s.host('startup')!
	defer { host.close() }
	first := host.attach(s.identity(), source, room)!
	other := host.attach(s.identity(), source, second)!
	if _ := host.schedule_recovery(fn (_ int, _ fn ()) {}) {
		assert false
	}
	source.append(second, 'opal')!
	s.sql(break_root)!
	// Deliver both notifications at the same event-loop boundary.
	mut state := host.state
	state.enter()!
	blocked := source.append(room, 'malachite')!
	healthy := source.append(second, 'agate')!
	state.leave()
	assert s.queue.len == 1
	assert s.queue[0].ms == field(trace, 'timers').as_array().last().int()
	assert s.queue[0].ms == 1000
	assert host.recovery().scheduled && !host.recovery().scanning
	assert host.recovery().unresolved == 1 && host.recovery().failures == 1
	assert other.search('agate', 0, 5)!.indexed_through == healthy
	assert first.search('malachite', 0, 5)!.indexed_through == 0
	task := s.queue[0]
	task.fire()
	assert host.recovery().failures == field(trace, 'failures').u64()
	assert host.recovery().failures == field(idle, 'failures').u64()
	assert host.recovery().retries == 1 && host.recovery().unresolved == 1
	assert !host.recovery().scheduled && !host.recovery().scanning
	task.fire()
	assert first.search('malachite', 0, 5)!.hits.len == 0
	assert s.queue.len == 1 && host.recovery().retries == 1
	s.sql('DROP TRIGGER interrupt')!
	source.append(second, 'jasper')!
	assert first.search('malachite', 0, 5)!.hits.map(it.entry) == [blocked]
	assert host.recovery().unresolved == 0
	s.sql(break_root)!
	source.append(room, 'hidden')!
	assert s.queue.len == 2
	s.revoked = true
	s.queue[1].fire()
	assert first.stopped()
	assert host.recovery().unresolved == 0
	s.revoked = false
	rebound := host.attach(s.identity(), source, room)!
	assert s.queue.len == 3
	source.append(second, 'other')!
	assert s.queue.len == 4
	before := host.recovery()
	s.queue[2].fire()
	assert before == host.recovery()
	host.close()
	assert rebound.stopped()
	s.queue[3].fire()
	assert !host.recovery().scheduled && host.recovery().unresolved == 0
	assert before.retries == host.recovery().retries
}

fn test_exact_prefix_survives_repair_and_replaced_generation_is_fenced() ! {
	trace := delivery_trace(1)!
	assert field(trace, 'ops').as_array().filter(it.as_array()[0].str() == 'trim').len == 1
	mut s := delivery_root()!
	defer { os.rmdir_all(s.root) or {} }
	a := s.transcript('create')!
	room := a.root(durable.ConversationOptions{})!
	first := a.append(room, 'quartz survives')!
	a.close()
	file := storage.private_sqlite_path(s.root, chord.database)!
	backup := os.join_path(s.root, 'before.sqlite')
	os.cp(file, backup)!
	host := s.host('startup')!
	defer { host.close() }
	b := s.transcript('write')!
	host.attach(s.identity(), b, room)!
	client := s.reader(host)!
	good := client.search('survives', 5)![0]
	viewer := s.reader(host)!
	key := HistoryKey{s.session, room}
	index := host.state.index
	held := index.lookup(key)!
	tail := b.append(room, 'quartz lost')!
	lost := viewer.search('lost', 5)![0]
	b.close()
	os.cp(backup, file)!
	c := s.transcript('write')!
	defer { c.close() }
	before := host.recovery()
	w := host.attach(s.identity(), c, room)!
	assert host.recovery().attempts == before.attempts
	assert w.search('quartz', 0, 5)!.hits.map(it.entry) == [first]
	assert index.lookup(key)!.generation != held.generation
	assert index.publish(key, HistoryBatch{held, tail, sha('late'), []Spoken{}})!.removed
	client.open(good.id)!
	if _ := viewer.open(lost.id) {
		assert false
	}
	assert s.links == [first]
	assert c.append(room, 'quartz new')! == tail
	assert w.search('quartz', 0, 5)!.hits.map(it.entry) == [tail, first]
	if _ := viewer.open(lost.id) {
		assert false
	}
}

fn test_reopen_after_first_durable_receipt_and_abandoned_read() ! {
	trace := delivery_trace(2)!
	reload := delivery_trace(7)!
	mut s := delivery_root()!
	defer { os.rmdir_all(s.root) or {} }
	first := s.transcript('create')!
	room := first.root(durable.ConversationOptions{})!
	first.close()
	ops := field(trace, 'ops').as_array()
	assert ops[1].as_array().len == 4 && ops[2].as_array()[0].str() == 'bookmark'
	assert ops[2].as_array()[4].int() == ops[3].as_array()[2].int()
	total := ops.last().as_array()[4].int() - 1
	assert total == 201
	store := durable.open_chord_store(s.root, s.session, 'write', 'demo')!
	mut writes := []json2.Any{}
	for i in 0 .. total {
		mut item := {
			'id':             json2.Any(i + 8)
			'conversationId': json2.Any(room)
			'kind':           json2.Any('test.marker')
		}
		if i == 0 || i == total - 1 {
			item['kind'] = 'pi.user'
			item['model'] = [json2.Any({
				'role':      json2.Any('user')
				'content':   'tourmaline ' + i.str()
				'timestamp': if i == 0 { 0 } else { 1 }
			})]
		}
		writes << json2.Any({
			'type':  json2.Any('entry')
			'value': json2.Any(item)
		})
	}
	frame := encode({
		'expectedSequence': field(store.status()!.as_map(), 'lastSequence')
		'batches':          [json2.Any(writes)]
	})
	assert !store.commit(frame, fn (_ int, _ i64) {})!.refused
	store.close()
	source := s.transcript('write')!
	defer { source.close() }
	feed := source.follow_local(s.root, s.session, room, fn () {})!
	key := HistoryKey{s.session, room}
	idx := new_index(s.root, 'billing', true)!
	page := feed.page(0, '')!
	batch, _ := history_batch(idx.lookup(key)!, page, 0)
	assert batch.through == ops[1].as_array()[3].i64() + 6
	idx.publish(key, batch)!
	// Drop the receipt and discard all page state before reconnecting.
	feed.detach()
	host := s.host('running')!
	defer { host.close() }
	client := s.reader(host)!
	assert client.search('tourmaline', 10)!.map(it.entry) == [i64(8)]
	w := host.attach(s.identity(), source, room)!
	assert host.recovery().pages + 1 == u64(field(trace, 'pages').as_array().len)
	assert client.search('tourmaline', 10)!.map(it.entry) == [i64(total + 7), 8]
	w.close()
	pending := source.append(room, 'tourmaline newest')!
	reader := source.follow_local(s.root, s.session, room, fn () {})!
	pos := host.state.index.lookup(key)!
	unpublished := reader.page(pos.through, pos.marker)!
	assert unpublished.entries.len == 1
	reader.detach()
	assert !reader.active()
	host.close()
	assert field(reload, 'starts').int() == 2
	replacement := s.host('running')!
	defer { replacement.close() }
	resumed := replacement.attach(s.identity(), source, room)!
	assert replacement.recovery().pages == 1
	assert resumed.search('tourmaline', 0, 5)!.indexed_through == pending
	assert s.reader(replacement)!.search('tourmaline', 10)!.map(it.entry) == [pending, i64(total + 7),
		8]
}

fn test_one_buffered_page_across_oversized_messages() ! {
	trace := delivery_trace(3)!
	mut s := delivery_root()!
	defer { os.rmdir_all(s.root) or {} }
	index := new_index(s.root, 'billing', true)!
	key := HistoryKey{s.session, 1}
	mut held := index.lookup(key)!
	ops := field(trace, 'ops').as_array().filter(it.as_array()[0].str() == 'index')
	assert ops.len == 36
	mut offset := 0
	pages := field(trace, 'pages').as_array()
	assert pages.len == 2
	for page_at, spec in pages {
		count := spec.as_array()[2].int()
		mut entries := []json2.Any{}
		mut marks := []string{}
		for i in 0 .. count {
			id := offset + i + 2
			text := 'a '.repeat(132000) + 'siderite message' + (id - 2).str()
			msg := json2.Any({
				'role':      json2.Any('user')
				'content':   text
				'timestamp': id - 2
			})
			entries << json2.Any({
				'id':             json2.Any(id)
				'conversationId': 1
				'kind':           'pi.user'
				'model':          [msg]
			})
			marks << sha(text)
		}
		page := durable.LocalPage{ aligned: true, entries: entries, marks: marks, more: page_at + 1 < pages.len }
		last := field(entries.last().as_map(), 'id').i64()
		mut cursor := 0
		for cursor < count {
			batch, next := history_batch(held, page, cursor)
			op := ops[offset].as_array()
			assert next == cursor + 1 && batch.messages.len == 1
			assert held.through == op[2].i64() && batch.through == op[3].i64()
			ack := index.publish(key, batch)!
			assert ack.through == op[4].i64()
			rc := contracts.search_receipt(held.through, batch.through, ack.through, last, page.more, true)
			assert rc == if next < count {
				1
			} else if page.more {
				2
			} else {
				3
			}
			held = ack
			cursor = next
			offset++
		}
	}
	rows := index.visible(message_match('siderite'), [s.session], 100)!
	assert rows.len == 36
	for i, row in rows {
		assert row.target.entry == 37 - i
	}
}

fn test_branch_visibility_deletion_and_unstamped_schema() ! {
	fork := delivery_trace(0)!
	archive := delivery_trace(6)!
	assert field(fork, 'starts').int() == 2 && field(archive, 'failures').int() == 0
	mut s := delivery_root()!
	defer { os.rmdir_all(s.root) or {} }
	source := s.transcript('create')!
	defer { source.close() }
	root := source.root(durable.ConversationOptions{})!
	first := source.append(root, 'Remember the lapwing')!
	child := source.fork(root, first, durable.ConversationOptions{})!
	source.append(child, 'Inspect the tanzanite')!
	host := s.host('startup')!
	defer { host.close() }
	host.attach(s.identity(), source, root)!
	host.attach(s.identity(), source, child)!
	view := s.reader(host)!
	assert view.search('lapwing', 10)!.map(it.entry) == [first]
	assert view.search('tanzanite', 10)![0].conversation == child
	key := HistoryKey{s.session, root}
	later := host.state.index.lookup(key)!
	host.removed(sha('owner'), s.session)!
	assert view.search('lapwing', 10)!.len == 0
	assert host.state.index.publish(key, HistoryBatch{later, first + 1, sha('late'), []Spoken{}})!.removed
	s.sql('PRAGMA user_version=0; CREATE TABLE unrelated (id INTEGER)')!
	if _ := new_index(s.root, 'billing', true) {
		assert false
	}
	s.sql('DROP TABLE unrelated')!
	recovered := new_index(s.root, 'billing', true)!
	assert recovered.instance != host.state.index.instance
	assert recovered.lookup(key)!.removed
	if _ := host.state.index.lookup(key) {
		assert false
	}
	s.sql('PRAGMA user_version=99')!
	if _ := new_index(s.root, 'billing', true) {
		assert false
	}
}

fn delivery_stats(values []i64) json2.Any {
	mut sorted := values.clone()
	sorted.sort()
	return {
		'samples': json2.Any(values.len)
		'ns':      json2.Any(values.map(json2.Any(it)))
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
	}
}

fn test_retry_latency() ! {
	if os.getenv('HASHISH_SEARCH_DELIVERY_BENCH') != '1' { return }
	mut s := delivery_root()!
	defer { os.rmdir_all(s.root) or {} }
	source := s.transcript('create')!
	defer { source.close() }
	main := source.root(durable.ConversationOptions{})!
	host := s.host('startup')!
	defer { host.close() }
	w := host.attach(s.identity(), source, main)!
	c := s.reader(host)!
	mut times := []i64{}
	mut reads := []i64{}
	mut watch := time.new_stopwatch()
	for i in 0 .. 110 {
		s.sql(break_root)!
		entry := source.append(main, 'quartz ' + i.str())!
		assert host.recovery().scheduled && host.recovery().unresolved == 1
		s.sql('DROP TRIGGER interrupt')!
		task := s.queue[i]
		watch.restart()
		task.fire()
		write := watch.elapsed().nanoseconds()
		assert !host.recovery().scheduled && host.recovery().unresolved == 0
		assert w.search('quartz', 0, 1)!.indexed_through == entry
		mut panel := c.messages()
		req := panel.input('quartz')!
		watch.restart()
		reply := panel.run(req)
		assert panel.settle(reply)
		result := panel.view()
		read := watch.elapsed().nanoseconds()
		assert result.phase == 'ready' && result.hits.len > 0
		panel.close()
		if i >= 10 {
			times << write
			reads << read
		}
	}
	assert host.recovery().failures == 110 && host.recovery().retries == 110
	println(encode(json2.Any({
		'warmup': json2.Any(10)
		'retry':  delivery_stats(times)
		'panel':  delivery_stats(reads)
	})))
}
