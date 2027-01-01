module testing

import hashish.internal.model
import json2
import time

struct BaseExpectations {
	revision string
	rows []BaseCase
}

struct BaseCase {
	requested string
	choices []string
}

@[heap]
struct BaseProbe {
mut:
	calls int
	fail bool
	bad bool
	server string = 'server'
	worker string = 'worker'
	page string
}

fn (mut probe BaseProbe) reader() BaseReader {
	return fn [mut probe] () !BaseInputs {
		probe.calls++
		if probe.fail { return error('compiler-private-path') }
		return BaseInputs{
			server: if probe.bad { 'not-a-digest' } else { model.sha(probe.server) }
			worker: model.sha(probe.worker)
			page: if probe.page == '' { '' } else { model.sha(probe.page) }
		}
	}
}

fn base_worker(_ Runtime) !WorkerFacet {
	return WorkerFacet{ close: fn () ! {} }
}

fn base_changes() []WorkerEdit {
	return [WorkerEdit{plugin: 'inventory', load: base_worker}]
}

fn test_base_selection_and_restart_match_pi() ! {
	data := $embed_file('@VMODROOT/hashish/testing/testdata/pi-server-bases.json').to_string()
	pin := json2.decode[BaseExpectations](data)!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pin.rows.len == 3
	for row in pin.rows {
		mut probe := &BaseProbe{}
		options := Options{base_reader: probe.reader()}
		server := match row.requested {
			'default' { test_server(options)! }
			'recorded' { test_server(Options{ ...options, bases: .recorded })! }
			'installed' { test_server(Options{ ...options, bases: .installed })! }
			else { return error(unavailable) }
		}
		first := server.record_bases()!
		next := server.restart()!
		defer { next.close() or {} }
		probe.worker = 'after-restart'
		second := next.record_bases()!
		assert [first.mode.str(), second.mode.str()] == row.choices
		assert first.changed.len == 0 && second.changed.len == 0
		assert probe.calls == if row.requested == 'installed' { 0 } else { 2 }
		if _ := server.record_bases() { assert false }
		server.close()!
	}
}

fn test_base_changes_never_publish_or_overwrite_the_record() ! {
	mut probe := &BaseProbe{ fail: true }
	server := test_server(Options{
		plugins: [Plugin{name: 'inventory', worker: base_worker}]
		base_reader: probe.reader()
	})!
	defer { server.close() or {} }
	if _ := server.apply_workers(1, base_changes()) { assert false } else { assert err.msg() == unavailable }
	assert server.worker_revision()! == 1
	probe.fail = false
	probe.bad = true
	if _ := server.record_bases() { assert false }
	probe.bad = false
	assert server.apply_workers(1, base_changes())! == 2
	probe.worker = 'edited'
	probe.server = 'new'
	probe.page = 'first web build'
	assert server.record_bases()!.changed == ['server', 'worker', 'page']
	if _ := server.apply_workers(2, base_changes()) { assert false }
	assert server.worker_revision()! == 2
	probe.worker = 'worker'
	probe.server = 'server'
	assert server.record_bases()!.changed == ['page']
	probe.page = ''
	assert server.apply_workers(2, base_changes())! == 3
	probe.fail = true
	if _ := server.apply_workers(3, base_changes()) { assert false }
	assert server.worker_revision()! == 3
	probe.fail = false
	probe.page = 'replacement'
	next := server.restart()!
	defer { next.close() or {} }
	assert next.apply_workers(3, base_changes())! == 4
	probe.page = ''
	assert next.record_bases()!.changed == ['page']
}

fn test_installed_skips_the_reader_but_retains_registry_and_revision_checks() ! {
	mut probe := &BaseProbe{ fail: true }
	server := test_server(Options{
		plugins: [Plugin{name: 'inventory', worker: base_worker}, Plugin{name: 'plain'}]
		base_reader: probe.reader()
		bases: .installed
	})!
	defer { server.close() or {} }
	if _ := server.apply_workers(1, [WorkerEdit{plugin: 'plain', load: base_worker}]) { assert false }
	if _ := server.apply_workers(1, [WorkerEdit{plugin: 'unknown', load: base_worker}]) { assert false }
	if _ := server.apply_workers(1, [base_changes()[0], base_changes()[0]]) { assert false }
	assert server.apply_workers(1, base_changes())! == 2
	if _ := server.apply_workers(1, base_changes()) { assert false }
	assert probe.calls == 0
	single := test_plugin(Plugin{name: 'one'}, Facet{})!
	defer { single.close() or {} }
	if _ := single.record_bases() { assert false }
}

fn publish_while_reading(h Host) bool {
	h.apply_workers(1, base_changes()) or { return false }
	return true
}

fn stop_while_reading(h Host) bool {
	h.stop() or { return false }
	return true
}

fn test_stop_and_overlapping_update_during_source_read() ! {
	waiting := chan bool{cap: 1}
	resume := chan bool{cap: 1}
	server := test_server(Options{
		plugins: [Plugin{name: 'inventory', worker: base_worker}]
		base_reader: fn [waiting, resume] () !BaseInputs {
			waiting <- true
			select {
				_ := <-resume {}
				10 * time.second { return error(unavailable) }
			}
			return BaseInputs{server: model.sha('server'), worker: model.sha('worker')}
		}
	})!
	defer { server.close() or {} }
	active := spawn publish_while_reading(server)
	select {
		_ := <-waiting {}
		10 * time.second { return error(unavailable) }
	}
	assert server.worker_revision()! == 1
	if _ := server.record_bases() { assert false }
	if _ := server.apply_workers(1, base_changes()) { assert false }
	stop := spawn stop_while_reading(server)
	timer := time.new_stopwatch()
	for server.instance.live() && timer.elapsed() < 5 * time.second {
		time.sleep(time.millisecond)
	}
	resume <- true
	committed := active.wait()
	stopped := stop.wait()
	assert !committed
	assert stopped
	next := server.restart()!
	defer { next.close() or {} }
	assert next.worker_revision()! == 1
	println('Test server bases | 3 Pi policies, source changes, retries, stale edits and shutdown passed')
}
