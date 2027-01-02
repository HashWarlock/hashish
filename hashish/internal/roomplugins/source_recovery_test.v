module roomplugins

import hashish.internal.model
import hashish.internal.storage
import os
import rand
import time

@[heap]
struct ControlClock {
mut:
	generation i64 = 1
	now        i64 = 1000
}

fn (clock &ControlClock) service(root string, user string, started i64) !SourceControl {
	return source_control(root, 'checkout', model.sha(user), started, fn [clock] () i64 {
		return clock.generation
	}, fn [clock] () i64 {
		return clock.now
	})!
}

fn registry_case() string {
	return os.join_path(os.temp_dir(), 'vroom-sources-' + rand.uuid_v4())
}

fn listed_package(name string) string {
	return '{"source":"npm:${name}","label":"${name}","request":"npm:${name}","generation":null,"revision":1,"layer":"app","case":"current","repository":"${name}","admitted":true,"pinned":false,"pending":null,"wanted":null,"state":{"kind":"ready"},"running":{"kind":"npm","name":"${name}","version":"1.0.0"},"boundary":[],"shadows":[]}'
}

fn package_rows(items []string) string {
	return '{"kind":"ready","sources":[' + items.join(',') + '],"plugins":[]}'
}

fn staged_package(name string, version string) string {
	return '{"kind":"staged","source":"npm:${name}","label":"${name}","request":"npm:${name}","copy":"opaque-${name}","plugins":[{"manifest":{"name":"team.${name}","title":"${name}","version":"${version}","description":"Demo"},"requires":["team.base"]}],"offered":["team.base"],"warnings":[],"pinned":false,"against":{"revision":1},"artifact":{"kind":"npm","name":"${name}","version":"${version}"}}'
}

fn source_offer(name string) string {
	return '{"kind":"available","to":{"kind":"npm","name":"${name}","version":"2.0.0"},"blocked":null}'
}

fn source_work(h SourceControl, kind string) !SourceWork {
	work := h.pull() or { return error('Expected ${kind}') }
	assert work.kind == kind, work.body
	return work
}

fn source_empty(h SourceControl) {
	if item := h.pull() {
		assert false, item.kind
	}
}

fn source_lookup(h SourceControl) !string {
	id := h.call('lookUp', '{"source":"npm:alpha"}')!
	reading := source_work(h, 'request')!
	assert reading.task == id
	h.settle(reading.id, '{"kind":"request","source":"npm:alpha","request":"npm:alpha"}')!
	stage := source_work(h, 'stage')!
	h.settle(stage.id, staged_package('alpha', '1.1.0'))!
	response := source_work(h, 'answer')!
	assert !response.body.contains('opaque-alpha') && !response.body.contains('against')
	token := source_text(model.parse_json(response.body)!, 'ticket')
	assert token.len == 48
	return token
}

fn test_preview_expiry_single_take_and_queued_cancellation() ! {
	root := registry_case()
	defer { os.rmdir_all(root) or {} }
	mut clock := &ControlClock{}
	h := clock.service(root, 'owner', 100)!
	defer { h.close() }
	h.observe(package_rows([listed_package('other')]))!
	token := source_lookup(h)!
	h.call('setAutomatic', '{"on":false}')!
	source_work(h, 'answer')!
	clock.now += 3599999
	h.tick()!
	source_empty(h)
	clock.now++
	h.tick()!
	expired := source_work(h, 'discard')!
	assert expired.body.contains('opaque-alpha')
	h.call('install', '{"ticket":"${token}","turnOn":[]}')!
	refusal := source_work(h, 'answer')!
	assert refusal.body.contains('refused')
	next := source_lookup(h)!
	h.call('removeSource', '{"source":"npm:other"}')!
	work := source_work(h, 'submit')!
	task := h.call('install', '{"ticket":"${next}","turnOn":[]}')!
	source_empty(h)
	h.abandon(task)
	cancelled := source_work(h, 'discard')!
	assert cancelled.body.contains('opaque-alpha')
	h.abandon(task)
	h.failed(work.id)!
	source_work(h, 'invalid')!
	source_empty(h)
	h.close()
	source_empty(h)
	path := storage.private_sqlite_path(root, checks_path)!
	assert !os.read_file(path)!.contains(token)
}

fn test_check_limits_join_reopen_and_prune() ! {
	root := registry_case()
	defer { os.rmdir_all(root) or {} }
	mut clock := &ControlClock{}
	names := ['alpha', 'beta', 'delta', 'omega', 'epsilon', 'zeta']
	rows := names.map(listed_package(it))
	feed := package_rows(rows)
	h := clock.service(root, 'owner', 100)!
	defer { h.close() }
	h.observe(feed)!
	h.tick()!
	one := h.call('checkUpdates', '{}')!
	two := h.call('checkUpdates', '{}')!
	mut checks := []SourceWork{}
	for _ in 0 .. 4 { checks << source_work(h, 'check')! }
	source_empty(h)
	assert h.status()!.contains('"running":true')
	h.settle(checks[3].id, '{"kind":"current"}')!
	checks << source_work(h, 'check')!
	source_empty(h)
	h.failed(checks[2].id)!
	checks << source_work(h, 'check')!
	source_empty(h)
	for at in [4, 5, 1, 0] { h.settle(checks[at].id, source_offer(names[at]))! }
	a := source_work(h, 'answer')!
	b := source_work(h, 'answer')!
	assert a.task == one && b.task == two && a.body == b.body
	assert h.status()!.contains('"available":4')
	h.close()
	same := clock.service(root, 'owner', 100)!
	defer { same.close() }
	same.observe(feed)!
	assert same.status()!.contains('"available":4')
	clock.now += 86399999
	same.tick()!
	source_empty(same)
	clock.now++
	same.tick()!
	source_work(same, 'check')!
	same.close()
	later := clock.service(root, 'owner', 100)!
	defer { later.close() }
	later.observe('{"kind":"starting"}')!
	later.observe(feed)!
	assert later.status()!.contains('"available":4')
	later.observe(package_rows([]))!
	later.observe(feed)!
	assert later.status()!.contains('"available":0')
	later.tick()!
	source_work(later, 'check')!
}

fn test_source_revisions_and_reissued_grants() ! {
	root := registry_case()
	defer { os.rmdir_all(root) or {} }
	mut clock := &ControlClock{}
	h := clock.service(root, 'owner', 100)!
	defer { h.close() }
	feed := package_rows([listed_package('alpha')])
	h.observe(feed)!
	h.call('update', '{"source":"npm:alpha"}')!
	staging := source_work(h, 'stage')!
	h.settle(staging.id, staged_package('alpha', '2.0.0'))!
	h.observe(feed.replace('"revision":1', '"revision":2'))!
	superseded := source_work(h, 'discard')!
	assert superseded.body.contains('opaque-alpha')
	source_work(h, 'invalid')!
	source_empty(h)
	h.call('update', '{"source":"npm:alpha"}')!
	late := source_work(h, 'stage')!
	clock.generation++
	if _ := h.status() {
		assert false
	}
	h.settle(late.id, staged_package('alpha', '1.1.0'))!
	source_work(h, 'discard')!
	if _ := h.settle(late.id, '{}') {
		assert false
	}
	source_empty(h)
	other := clock.service(root, 'owner', 100)!
	defer { other.close() }
	other.observe(feed)!
	other.call('update', '{"source":"npm:alpha"}')!
	issued := source_work(other, 'stage')!
	assert issued.id != late.id
	if _ := other.settle(late.id, staged_package('alpha', '1.1.0')) {
		assert false
	}
	other.failed(issued.id)!
	failure := source_work(other, 'answer')!
	assert failure.body.contains('failed')
	clock.now--
	if _ := other.status() {
		assert false
	}
}

fn test_separate_lanes_and_base_ownership() ! {
	root := registry_case()
	defer { os.rmdir_all(root) or {} }
	clock := &ControlClock{}
	h := clock.service(root, 'owner', 100)!
	defer { h.close() }
	h.observe(package_rows([listed_package('beta'), listed_package('gamma')]))!
	token := source_lookup(h)!
	h.call('update', '{"source":"npm:beta"}')!
	fetch := source_work(h, 'stage')!
	queued := h.call('update', '{"source":"npm:gamma"}')!
	task := h.call('install', '{"ticket":"${token}","turnOn":["team.base"]}')!
	change := source_work(h, 'submit')!
	assert change.task == task
	source_empty(h)
	h.abandon(task)
	h.abandon(queued)
	h.failed(fetch.id)!
	failure := source_work(h, 'answer')!
	assert failure.body.contains('failed')
	h.settle(change.id, '{"changes":[{"source":"npm:alpha","outcome":{"kind":"installed","artifact":{"kind":"npm","name":"alpha","version":"1.1.0"}}}],"rollout":{"kind":"applied","record":null},"restartNeeded":false}')!
	on := source_work(h, 'switch')!
	assert on.body.contains('team.base')
	h.settle(on.id, '{"kind":"delivered","switched":[{"plugin":"team.base","on":true}]}')!
	source_empty(h)
	h.close()
	source_empty(h)
}

fn test_invalid_calls_private_schedule_and_stale_writer() ! {
	root := registry_case()
	defer { os.rmdir_all(root) or {} }
	clock := &ControlClock{}
	a := clock.service(root, 'one', 100)!
	defer { a.close() }
	b := clock.service(root, 'one', 100)!
	defer { b.close() }
	c := clock.service(root, 'two', 100)!
	defer { c.close() }
	feed := package_rows([listed_package('alpha')])
	for host in [a, b, c] { host.observe(feed)! }
	for args in ['{"on":1}', '{"on":true,"owner":true}', '{"on":true,"on":false}'] {
		if _ := a.call('setAutomatic', args) {
			assert false
		}
	}
	if _ := a.call('install', '{"ticket":"test","turnOn":["team.base","team.base"]}') {
		assert false
	}
	if _ := a.observe(feed.replace('"request":"npm:alpha"', '"request":"git:https://user:password@example.invalid/repo"')) {
		assert false
	}
	if _ := a.observe(package_rows([listed_package('alpha'), listed_package('alpha')])) {
		assert false
	}
	assert !os.exists(root)
	a.call('setAutomatic', '{"on":false}')!
	source_work(a, 'answer')!
	if _ := b.call('setAutomatic', '{"on":true}') {
		assert false
	}
	c.call('setAutomatic', '{"on":true}')!
	source_work(c, 'answer')!
	for user in ['one', 'two'] {
		control := clock.service(root, user, 100)!
		state := model.parse_json(control.status()!)!
		assert source_flag(source_value(state, 'updates'), 'automatic') == (user == 'two')
		control.close()
	}
	path := storage.private_sqlite_path(root, checks_path)!
	$if !windows {
		assert os.lstat(path)!.mode & 0o777 == 0o600
	}
	assert !os.read_file(path)!.contains('checkout')
	os.write_file(path, 'broken store')!
	if _ := clock.service(root, 'one', 100) {
		assert false
	}
	assert os.read_file(path)! == 'broken store'
}

fn test_source_listing_timings() ! {
	if os.getenv('HASHISH_SOURCE_BENCH') != '1' { return }
	root := registry_case()
	defer { os.rmdir_all(root) or {} }
	clock := &ControlClock{}
	h := clock.service(root, 'owner', 100)!
	defer { h.close() }
	mut rows := []string{}
	for i in 0 .. 24 { rows << listed_package('sample-${i}') }
	h.observe(package_rows(rows))!
	for i in 0 .. 105 {
		mut watch := time.new_stopwatch()
		view := h.status()!
		read := watch.elapsed().nanoseconds()
		assert source_list(model.parse_json(view)!, 'rows').len == 24
		watch.restart()
		h.call('checkUpdates', '{}')!
		for _ in 0 .. 24 {
			work := source_work(h, 'check')!
			h.settle(work.id, '{"kind":"current"}')!
		}
		answer := source_work(h, 'answer')!
		written := watch.elapsed().nanoseconds()
		assert answer.body.contains('checkedAt')
		if i >= 5 { println('control_ns ${read} ${written}') }
	}
}

fn test_cancelled_check_subscribers_and_stale_queue() ! {
	root := registry_case()
	defer { os.rmdir_all(root) or {} }
	clock := &ControlClock{}
	h := clock.service(root, 'owner', 100)!
	defer { h.close() }
	feed := package_rows([listed_package('alpha')])
	h.observe(feed)!
	task := h.call('checkUpdates', '{}')!
	check := source_work(h, 'check')!
	for _ in 0 .. 300 {
		other := h.call('checkUpdates', '{}')!
		h.abandon(other)
	}
	assert h.desk.checks.waiters == [task]
	h.settle(check.id, source_offer('alpha'))!
	done := source_work(h, 'answer')!
	assert done.task == task
	source_empty(h)
	for _ in 0 .. 256 {
		h.call('update', '{}')!
	}
	h.observe(feed.replace('"revision":1', '"revision":2'))!
	for _ in 0 .. 256 {
		item := source_work(h, 'answer')!
		assert item.body.contains('refused')
	}
	source_empty(h)
}

fn test_source_identity_and_folder_copy() ! {
	assert !source_request_matches('npm:alpha', 'npm:other@1')
	assert source_request_matches('npm:alpha', 'npm:alpha@1')
	assert !source_request_matches('git:example.com/one', 'git:https://example.com/two')
	assert !source_request_matches('dir:/root/one', 'dir:/root/two')
	data := '{"kind":"staged","source":"dir:/sample","label":"sample","request":"dir:/sample","plugins":[],"offered":[],"warnings":[],"pinned":false,"against":{"revision":1},"artifact":{"kind":"dir","path":"/sample"}}'
	assert valid_staged_source(source_body(data)!)
	assert !valid_staged_source(source_body(data.replace('"plugins":[]', '"copy":"foreign","plugins":[]'))!)
	assert !valid_staged_source(source_body(staged_package('alpha', '2.0.0').replace('"copy":"opaque-alpha",', ''))!)
	assert !valid_source_row(source_body(listed_package('alpha').replace('"request":"npm:alpha"', '"request":"npm:other"'))!)
}
