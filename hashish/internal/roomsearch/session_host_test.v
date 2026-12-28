module roomsearch

import hashish.internal.chord
import hashish.internal.durable
import hashish.internal.model { encode, sha }
import hashish.internal.storage
import json2
import os
import rand
import time

struct SearchProbe {
mut:
	denied       string
	expire       string
	expired      int
	revoked      bool
	archived     bool
	worker_reads int
	stop_at      int
	title        string = 'Billing'
	opened       []string
}

fn private_dir() !string {
	root := os.join_path(os.temp_dir(), 'hashish-history-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn conversation(root string, session string, mode string) !durable.ConversationSession {
	return durable.open_conversations(root, session, mode, 'demo', durable.ConversationHost{
		authorize: fn (_ string, _ string) bool { return true }
	})!
}

fn reader_identity() SearchIdentity {
	return SearchIdentity{sha('person'), 'person', ''}
}

fn worker_identity(session string) SearchIdentity {
	return SearchIdentity{sha(session), 'worker', session}
}

fn search_host(root string, phase string, mut probe SearchProbe) !SessionSearch {
	return open_sessions(root, 'billing', phase,
		fn [mut probe] (who string, product string, name string, id i64, op string) SearchAccess {
			if product != 'billing' { return SearchAccess{} }
			mut allow := false
			match op {
				'history' {
					probe.worker_reads++
					allow = who == sha(name) && id > 0 && !probe.revoked
						&& (probe.stop_at == 0 || probe.worker_reads < probe.stop_at)
				}
				'search' { allow = who == sha('person') }
				'read' {
					if probe.expire == name { probe.expired++ }
					allow = who == sha('person') && name != probe.denied
						&& (probe.expire != name || probe.expired == 1)
				}
				'remove' { allow = who == sha('owner') }
				else {}
			}
			return SearchAccess{ allowed: allow, title: probe.title, path: ['Finance'], archived: probe.archived }
		})!
}

fn link(mut probe SearchProbe) fn (string, i64, i64) ! {
	return fn [mut probe] (selected string, conversation_id i64, entry i64) ! {
		probe.opened << [selected, conversation_id.str(), entry.str()].join('/')
	}
}

fn test_admission_continuous_index_history_and_reopen() ! {
	root := private_dir()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &SearchProbe{}
	session := rand.uuid_v4()
	source := conversation(root, session, 'create')!
	defer { source.close() }
	room := source.root(durable.ConversationOptions{})!
	host := search_host(root, 'startup', mut probe)!
	defer { host.close() }
	view := host.person(reader_identity())!
	assert view.commands().len == 0
	if _ := view.search('invoice', 5) {
		assert false
	}
	owner := worker_identity(session)
	if _ := host.person(owner) {
		assert false
	}
	for wrong in [reader_identity(), SearchIdentity{sha(session), 'person', session},
		SearchIdentity{sha('stranger'), 'worker', session}, SearchIdentity{'', 'worker', session},
		worker_identity(rand.uuid_v4())] {
		if _ := host.attach(wrong, source, room) {
			assert false
		}
	}
	if _ := host.attach(owner, source, room + 100) {
		assert false
	}
	w := host.attach(owner, source, room)!
	if _ := host.attach(owner, source, room) {
		assert false
	}
	assert w.search('invoice', 0, 20)!.indexed_through == 0
	first := source.append(room, 'Invoice review')!
	if _ := source.append(room, '') {
		assert false
	}
	last := source.append(room, 'Invoice review')!
	// An independent person sees the change before the worker ever queries it.
	view.register(link(mut probe))!
	assert view.commands() == ['pi.search.messages']
	hits := view.search('invoice', 5)!
	assert hits.map(it.entry) == [last, first]
	view.open(hits[1].id)!
	assert probe.opened == [[session, room.str(), first.str()].join('/')]
	result := w.search('invo*', 0, 1)!
	assert result.more && result.hits.len == 1 && result.hits[0].entry == last
	assert result.indexed_through == last
	assert w.search('"invoice review"', last, 10)!.hits.map(it.entry) == [first]
	assert w.search('review', first, 10)!.hits.len == 0
	assert w.search('review', 9007199254740991, 10)!.hits.len == 2
	if _ := w.search('bad', -1, 5) {
		assert false
	}
	if _ := w.search('bad', 9007199254740992, 5) {
		assert false
	}
	if _ := w.search('', 0, 5) {
		assert false
	}
	if _ := w.search('limit', 0, 21) {
		assert false
	}
	branch := source.fork(room, first, durable.ConversationOptions{})!
	child := host.attach(owner, source, branch)!
	id := source.append(branch, 'Invoice draft')!
	assert child.search('invoice', 0, 20)!.hits.map(it.entry) == [id]
	assert w.search('invoice', 0, 20)!.hits.map(it.entry) == [last, first]
	assert view.search('invoice', 10)!.len == 3
	w.close()
	assert w.stopped()
	mut tail := i64(0)
	for _ in 0 .. 34 { tail = source.append(room, 'Unindexed settlement')! }
	assert view.search('settlement', 2)!.len == 0
	source.close()
	assert host.state.workers.len == 0
	host.close()
	assert child.stopped()
	reopened := conversation(root, session, 'write')!
	defer { reopened.close() }
	next := search_host(root, 'running', mut probe)!
	defer { next.close() }
	resumed := next.attach(owner, reopened, room)!
	check := resumed.search('settlement', 0, 20)!
	assert check.more && check.hits.len == 20 && check.indexed_through == tail
	assert resumed.search('invoice', 0, 20)!.hits.map(it.entry) == [last, first]
	after := next.person(reader_identity())!
	after.register(link(mut probe))!
	assert after.search('settlement', 100)!.len == 34
	probe.stop_at = probe.worker_reads + 2
	if _ := resumed.search('settlement', 0, 10) {
		assert false
	}
	assert resumed.stopped()
	assert after.search('invoice', 10)!.len == 3
}

fn test_host_reranks_refreshes_place_and_rejects_stale_providers() ! {
	root := private_dir()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &SearchProbe{}
	host := search_host(root, 'startup', mut probe)!
	defer { host.close() }
	names := [rand.uuid_v4(), rand.uuid_v4()].sorted()
	for name in names {
		source := conversation(root, name, 'create')!
		room := source.root(durable.ConversationOptions{})!
		w := host.attach(worker_identity(name), source, room)!
		source.append(room, 'Dispatch approval')!
		w.close()
		source.close()
	}
	client := host.person(reader_identity())!
	second := host.person(reader_identity())!
	client.register(link(mut probe))!
	second.register(link(mut probe))!
	probe.denied = names[0]
	assert client.search('dispatch', 1)![0].session == names[1]
	probe.denied = ''
	probe.expire = names[0]
	assert client.search('dispatch', 1)![0].session == names[1]
	assert probe.expired == 2
	probe.expire = ''
	probe.title = 'Updated'
	probe.archived = true
	hits := client.search('dispatch', 10)!
	assert hits.len == 2 && hits[0].archived && hits[0].title == 'Updated' && hits[0].path == ['Finance']
	if _ := second.open(hits[0].id) {
		assert false
	}
	probe.denied = names[0]
	if _ := client.open(hits[0].id) {
		assert false
	}
	probe.denied = ''
	client.unregister()
	assert client.commands().len == 0
	if _ := client.open(hits[1].id) {
		assert false
	}
	client.register(link(mut probe))!
	if _ := client.open(hits[1].id) {
		assert false
	}
	assert probe.opened.len == 0
	recent := client.search('dispatch', 1)![0]
	client.open(recent.id)!
	assert probe.opened.len == 1
	client.close()
	if _ := client.register(link(mut probe)) {
		assert false
	}
	assert second.commands().len == 1
}

fn test_removal_is_persistent_across_clients_and_late_commits() ! {
	root := private_dir()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &SearchProbe{}
	session := rand.uuid_v4()
	source := conversation(root, session, 'create')!
	defer { source.close() }
	room := source.root(durable.ConversationOptions{})!
	a := search_host(root, 'startup', mut probe)!
	defer { a.close() }
	b := search_host(root, 'running', mut probe)!
	defer { b.close() }
	w := a.attach(worker_identity(session), source, room)!
	source.append(room, 'Quarterly report')!
	client := a.person(reader_identity())!
	other := b.person(reader_identity())!
	client.register(link(mut probe))!
	other.register(link(mut probe))!
	probe.archived = true
	first := client.search('quarterly', 1)![0]
	second := other.search('quarterly', 1)![0]
	assert first.archived && second.archived
	if _ := b.removed(sha('stranger'), session) {
		assert false
	}
	other.open(second.id)!
	b.removed(sha('owner'), session)!
	b.removed(sha('owner'), session)!
	if _ := client.open(first.id) {
		assert false
	}
	if _ := other.open(second.id) {
		assert false
	}
	assert probe.opened.len == 1
	// The authoritative lifecycle belongs to the caller. A late commit
	// delivered by a stale worker cannot undo the search tombstone.
	source.append(room, 'New quarterly report')!
	assert w.stopped()
	if _ := w.search('quarterly', 0, 5) {
		assert false
	}
	assert client.search('quarterly', 10)!.len == 0
	c := search_host(root, 'running', mut probe)!
	defer { c.close() }
	if _ := c.attach(worker_identity(session), source, room) {
		assert false
	}
	mut db := c.state.index.connect(false, false)!
	defer { db.close() }
	for table in ['cursors', 'messages', 'message_search'] {
		assert db.query('SELECT count(*) FROM ' + table, [])! == [['0']]
	}
}

fn test_index_failure_stops_only_its_host_and_reopening_catches_up() ! {
	root := private_dir()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &SearchProbe{}
	session := rand.uuid_v4()
	source := conversation(root, session, 'create')!
	defer { source.close() }
	room := source.root(durable.ConversationOptions{})!
	file := storage.private_sqlite_path(root, history_file('billing'))!
	if _ := search_host(root, 'running', mut probe) {
		assert false
	}
	assert !os.exists(file)
	a := search_host(root, 'startup', mut probe)!
	defer { a.close() }
	b := search_host(root, 'running', mut probe)!
	defer { b.close() }
	w := a.attach(worker_identity(session), source, room)!
	client := a.person(reader_identity())!
	client.register(link(mut probe))!
	other := b.person(reader_identity())!
	other.register(link(mut probe))!
	first := source.append(room, 'Invoice review')!
	stale := client.search('invoice', 1)![0]
	mut bad := storage.private_sqlite_writer(root, history_file('billing'))!
	bad.exec("CREATE TRIGGER fail_index BEFORE INSERT ON cursors BEGIN SELECT RAISE(ABORT,'private trace'); END")!
	bad.close()
	tail := source.append(room, 'Invoice paid')!
	assert w.stopped() && client.commands().len == 0
	if _ := w.search('invoice', 0, 5) {
		assert false
	}
	if _ := client.search('invoice', 5) {
		assert false
	} else {
		assert err.msg() == search_error
	}
	if _ := client.open(stale.id) {
		assert false
	}
	assert other.search('invoice', 5)!.map(it.entry) == [first]
	mut repair := storage.private_sqlite_writer(root, history_file('billing'))!
	repair.exec('DROP TRIGGER fail_index')!
	repair.close()
	reloaded := search_host(root, 'running', mut probe)!
	recovered := reloaded.attach(worker_identity(session), source, room)!
	assert recovered.search('paid', 0, 5)!.hits.map(it.entry) == [tail]
	assert other.search('invoice', 5)!.len == 2
	reloaded.close()
	mut incompatible := storage.private_sqlite_writer(root, history_file('billing'))!
	incompatible.exec('PRAGMA user_version=99')!
	incompatible.close()
	if _ := search_host(root, 'running', mut probe) {
		assert false
	}
	if _ := other.search('invoice', 5) {
		assert false
	}
	assert other.commands().len == 0
	mut restore := storage.private_sqlite_writer(root, history_file('billing'))!
	assert restore.query('PRAGMA user_version', [])! == [['99']]
	restore.exec('PRAGMA user_version=1')!
	restore.close()
	retry := search_host(root, 'running', mut probe)!
	defer { retry.close() }
	restored := retry.person(reader_identity())!
	restored.register(link(mut probe))!
	assert restored.search('invoice', 5)!.len == 2
	if _ := other.search('invoice', 5) {
		assert false
	}
}

fn test_restored_source_with_same_entry_id_replaces_text_and_retires_link() ! {
	root := private_dir()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &SearchProbe{}
	session := rand.uuid_v4()
	a := conversation(root, session, 'create')!
	room := a.root(durable.ConversationOptions{})!
	a.append(room, 'Invoice review')!
	a.close()
	file := storage.private_sqlite_path(root, chord.database)!
	backup := os.join_path(root, 'before.sqlite')
	os.cp(file, backup)!
	host := search_host(root, 'startup', mut probe)!
	defer { host.close() }
	b := conversation(root, session, 'write')!
	w := host.attach(worker_identity(session), b, room)!
	lost := b.append(room, 'Draft release')!
	client := host.person(reader_identity())!
	client.register(link(mut probe))!
	stale := client.search('draft', 1)![0]
	assert stale.entry == lost
	b.close()
	assert w.stopped() && host.state.workers.len == 0
	os.cp(backup, file)!
	c := conversation(root, session, 'write')!
	defer { c.close() }
	restored := c.append(room, 'Published release')!
	assert restored == lost
	live := host.attach(worker_identity(session), c, room)!
	if _ := client.open(stale.id) {
		assert false
	}
	assert probe.opened.len == 0
	assert live.search('draft', 0, 20)!.hits.len == 0
	assert live.search('invoice', 0, 20)!.hits.len == 1
	assert live.search('published', 0, 20)!.hits.map(it.entry) == [restored]
	client.open(client.search('published', 1)![0].id)!
	assert probe.opened.len == 1
}

fn test_index_replacement_fences_old_worker_and_rejects_wrong_product() ! {
	root := private_dir()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &SearchProbe{}
	session := rand.uuid_v4()
	source := conversation(root, session, 'create')!
	defer { source.close() }
	room := source.root(durable.ConversationOptions{})!
	a := search_host(root, 'startup', mut probe)!
	defer { a.close() }
	w := a.attach(worker_identity(session), source, room)!
	source.append(room, 'One')!
	file := storage.private_sqlite_path(root, history_file('billing'))!
	os.rename(file, file + '.old')!
	if _ := search_host(root, 'running', mut probe) {
		assert false
	}
	assert !os.exists(file)
	b := search_host(root, 'startup', mut probe)!
	defer { b.close() }
	source.append(room, 'Two')!
	assert w.stopped() && a.state.closed
	reader := b.person(reader_identity())!
	reader.register(link(mut probe))!
	assert reader.search('two', 5)!.len == 0
	resumed := b.attach(worker_identity(session), source, room)!
	assert resumed.search('two', 0, 5)!.hits.len == 1
	os.cp(file, storage.private_sqlite_path(root, history_file('delivery'))!)!
	if _ := new_index(root, 'delivery', false) {
		assert false
	}
}

fn test_expired_worker_does_not_index_later_messages() ! {
	root := private_dir()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &SearchProbe{}
	session := rand.uuid_v4()
	source := conversation(root, session, 'create')!
	defer { source.close() }
	room := source.root(durable.ConversationOptions{})!
	host := search_host(root, 'startup', mut probe)!
	defer { host.close() }
	w := host.attach(worker_identity(session), source, room)!
	first := source.append(room, 'First')!
	probe.revoked = true
	last := source.append(room, 'Second')!
	assert w.stopped()
	client := host.person(reader_identity())!
	client.register(link(mut probe))!
	assert client.search('first', 5)!.map(it.entry) == [first]
	assert client.search('second', 5)!.len == 0
	probe.revoked = false
	if _ := w.search('second', 0, 5) {
		assert false
	}
	host.attach(worker_identity(session), source, room)!
	assert client.search('second', 5)!.map(it.entry) == [last]
}

fn timing(samples []i64) json2.Any {
	mut sorted := samples.clone()
	sorted.sort()
	return {
		'warmup':  json2.Any(10)
		'samples': samples.len
		'ns':      json2.Any(samples.map(json2.Any(it)))
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
	}
}

fn test_session_benchmark() ! {
	if os.getenv('HASHISH_SESSION_SEARCH_BENCH') != '1' { return }
	root := private_dir()!
	defer { os.rmdir_all(root) or {} }
	mut probe := &SearchProbe{}
	session := rand.uuid_v4()
	source := conversation(root, session, 'create')!
	defer { source.close() }
	room := source.root(durable.ConversationOptions{})!
	host := search_host(root, 'startup', mut probe)!
	defer { host.close() }
	w := host.attach(worker_identity(session), source, room)!
	client := host.person(reader_identity())!
	client.register(link(mut probe))!
	mut commit := []i64{}
	mut history := []i64{}
	mut command := []i64{}
	for iteration in 0 .. 110 {
		mut timer := time.new_stopwatch()
		entry := source.append(room, 'Invoice review approved')!
		a := timer.elapsed().nanoseconds()
		timer.restart()
		page := w.search('invo*', 0, 5)!
		b := timer.elapsed().nanoseconds()
		assert page.indexed_through == entry && page.hits[0].entry == entry
		timer.restart()
		hits := client.search('invoice', 5)!
		client.open(hits[0].id)!
		c := timer.elapsed().nanoseconds()
		assert hits[0].entry == entry && probe.opened.last() == [session, room.str(), entry.str()].join('/')
		if iteration >= 10 {
			commit << a
			history << b
			command << c
		}
	}
	println(encode(json2.Any({
		'entries': json2.Any(110)
		'limit':   5
		'append':  timing(commit)
		'history': timing(history)
		'command': timing(command)
	})))
}
