module testing

import hashish.internal.model { str_field }
import json2
import os
import time

struct EditTrace {
	revision string
	edits    []EditRow
}

struct EditRow {
	op       string
	changed  []string
	refuse   string
	prepared []string
	versions map[string]int
	failed   []string
}

@[heap]
struct EditRecorder {
mut:
	prepared []string
	stopped  []string
	refuse   string
	roots    []string
	calls    []string
}

fn edit_tool() Tool {
	return Tool{
		name:        'inspect'
		replay_safe: true
		accept:      fn (args json2.Any) bool {
			return str_field(args.as_map(), 'product') == 'billing'
		}
		execute:     fn (_ string, _ json2.Any) !json2.Any {
			return error('The unbound action must never run')
		}
	}
}

fn (mut log EditRecorder) prepare(name string, version int) WorkerFactory {
	return fn [name, version, mut log] (rt Runtime) !WorkerFacet {
		assert rt.kind == 'worker' && rt.session != ''
		assert os.is_dir(rt.dirs.home)
		log.prepared << name
		log.roots << rt.dirs.root
		if name == log.refuse { return error('private failure details') }
		key := name + '-' + version.str()
		mut actions := map[string]WorkerAction{}
		if name == 'inventory' {
			actions['inspect'] = fn [key, mut log] (id string, _ json2.Any) !json2.Any {
				log.calls << key + '/' + id
				return {
					'text': json2.Any(key)
				}
			}
		}
		return WorkerFacet{
			actions:  actions
			sections: {
				name: key
			}
			close:    fn [mut log, key] () ! {
				log.stopped << key
			}
		}
	}
}

fn (mut log EditRecorder) server() !Host {
	return test_server(Options{
		plugins: [
			test_model_provider(),
			Plugin{ name: 'inventory', repository: 'suite', worker: log.prepare('inventory', 1), tools: [edit_tool()] },
			Plugin{ name: 'review', repository: 'suite', worker: log.prepare('review', 1) },
			Plugin{ name: 'other', worker: log.prepare('other', 1) },
			Plugin{ name: 'plain' },
		]
	})!
}

fn edit_call() !string {
	return call_answer('inspect', json2.Any({
		'product': json2.Any('billing')
	}))!
}

fn test_chord_loads_only_changed_objects_and_retries_a_failed_edit() ! {
	raw := $embed_file('@VMODROOT/hashish/testing/testdata/pi-testing.json').to_string()
	rows := json2.decode[EditTrace](raw)!
	assert rows.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert rows.edits.len == 9 && rows.edits[0].op == 'start'
	mut log := &EditRecorder{}
	server := log.server()!
	defer { server.close() or {} }
	h := test_harness(server, HarnessOptions{
		plugins:  ['suite']
		sections: {
			'goal': 'ship'
		}
	})!
	mut started := 0
	for i, row in rows.edits {
		log.refuse = row.refuse
		mut failed := []string{}
		if row.changed.len > 0 {
			version := server.worker_revision()!
			mut edits := []WorkerEdit{}
			for name in row.changed { edits << WorkerEdit{name, log.prepare(name, version + 1)} }
			assert server.apply_workers(version, edits)! == version + 1
		}
		match row.op {
			'start' {
				assert i == 0
			}
			'restart' { h.restart()! }
			'reload' {
				h.reload_workers() or {
					assert !err.msg().contains('private')
					if err is WorkerFailure { failed = err.plugins.clone() } else { return err }
				}
			}
			else { return error('Unexpected worker operation') }
		}
		assert h.worker_revision()! == server.worker_revision()!
		assert h.worker_versions()! == row.versions, 'versions at step ' + i.str()
		assert log.prepared == row.prepared, 'prepared at step ' + i.str()
		assert failed == row.failed
		started += log.prepared.len - failed.len
		log.prepared.clear()
		h.respond([edit_call()!, 'Ready'])!
		assert h.ask('Inspect Billing')! == 'Ready'
		parts := h.sections()!
		assert parts.len == 3 && parts['goal'] == 'ship'
		for name, version in row.versions {
			assert parts[name] == name + '-' + version.str()
		}
		assert h.results()!.last().text == parts['inventory']
	}
	assert log.calls.len == rows.edits.len
	assert log.stopped.len == started - 2
	h.close()!
	assert log.stopped.len == started
	assert !os.exists(h.dirs.root)
	assert log.roots.all(it == h.dirs.root)
	if os.getenv('HASHISH_TEST_EDITS_BENCH') != '1' {
		println('Compared ' + rows.edits.len.str() + ' pinned worker operations, ' + started.str() + ' cleanups and ' + log.calls.len.str() + ' durable tool results.')
	}
}

fn test_pending_tool_reopens_the_accepting_version_and_then_allows_edits() ! {
	mut log := &EditRecorder{}
	server := log.server()!
	defer { server.close() or {} }
	h := test_harness(server, HarnessOptions{ plugins: ['inventory'] })!
	call := edit_call()!
	h.respond([call, 'First', call, 'Second'])!
	h.submit('first', 'Inspect')!
	h.step()!
	assert log.calls.len == 0
	assert server.apply_workers(1, [WorkerEdit{'inventory', log.prepare('inventory', 2)}])! == 2
	mut denied := false
	h.reload_workers() or { denied = true }
	assert denied
	h.restart()!
	assert h.worker_revision()! == 1
	assert h.settle('first')! == 'First'
	assert h.results()!.last().text == 'inventory-1'
	assert log.calls.len == 1
	h.reload_workers()!
	assert h.worker_revision()! == 2
	assert h.ask('Next')! == 'Second'
	assert h.results()!.last().text == 'inventory-2'
	assert log.calls.len == 2
	assert log.stopped == ['inventory-1', 'inventory-1']
	mut blocked := false
	h.reload([Update{'inventory', 'inspect', 1, true, edit_tool().execute}]) or { blocked = true }
	assert blocked
	h.close()!
	assert log.stopped.last() == 'inventory-2'
}

fn test_worker_batch_refusals_and_failed_setup_are_clean() ! {
	mut log := &EditRecorder{}
	s := log.server()!
	defer { s.close() or {} }
	good := WorkerEdit{'inventory', log.prepare('inventory', 2)}
	for batch in [[]WorkerEdit{}, [good, good], [good, WorkerEdit{'plain', good.load}],
		[WorkerEdit{'absent', good.load}], [WorkerEdit{'pi.test-model-provider', good.load}]] {
		if _ := s.apply_workers(1, batch) {
			assert false
		}
		assert s.worker_revision()! == 1
	}
	log.refuse = 'review'
	if _ := test_harness(s, HarnessOptions{ plugins: ['suite'] }) {
		assert false
	}
	assert log.stopped == ['inventory-1']
	assert !os.exists(log.roots[0])
	log.refuse = ''
	h := test_harness(s, HarnessOptions{ plugins: ['suite'] })!
	assert s.apply_workers(1, [good])! == 2
	if _ := s.apply_workers(1, [good]) {
		assert false
	}
	// A factory for another plugin cannot replace an undeclared action.
	assert s.apply_workers(2, [WorkerEdit{'review', good.load}])! == 3
	mut denied := false
	h.reload_workers() or { denied = true }
	assert denied && h.worker_revision()! == 1
	assert log.stopped.len == 3
	assert s.apply_workers(3, [WorkerEdit{'review', log.prepare('review', 4)}])! == 4
	h.reload_workers()!
	assert h.worker_versions()! == {
		'inventory': 2
		'review':    4
	}
	next := s.restart()!
	defer { next.close() or {} }
	assert !os.exists(h.dirs.root)
	assert next.worker_revision()! == 4
	if _ := s.worker_revision() {
		assert false
	}
	h2 := test_harness(next, HarnessOptions{ plugins: ['suite'] })!
	assert h2.worker_versions()! == {
		'inventory': 2
		'review':    4
	}
}

fn test_worker_edit_cost() ! {
	mut log := &EditRecorder{}
	s := log.server()!
	defer { s.close() or {} }
	h := test_harness(s, HarnessOptions{ plugins: ['suite'] })!
	mut durations := []i64{}
	for v in 1 .. 31 {
		edit := WorkerEdit{'review', log.prepare('review', v + 1)}
		sw := time.new_stopwatch()
		s.apply_workers(v, [edit])!
		h.reload_workers()!
		durations << sw.elapsed().nanoseconds()
		assert h.worker_versions()!['review'] == v + 1
	}
	assert log.stopped.len == 30
	println(json2.encode({
		'reload': durations
	}))
}

fn test_replaced_snapshot_cannot_commit_during_an_older_setup() ! {
	mut log := &EditRecorder{}
	s := log.server()!
	defer { s.close() or {} }
	h := test_harness(s, HarnessOptions{
		plugins:  ['suite']
		sections: {
			'goal': 'ship'
		}
	})!
	// Have setup apply a newer edit before returning. This exercises the
	// exact interleaving without a scheduler race or a sleep.
	old := log.prepare('inventory', 2)
	fresh := log.prepare('inventory', 3)
	racing := fn [s, old, fresh] (rt Runtime) !WorkerFacet {
		obj := old(rt)!
		assert s.apply_workers(2, [WorkerEdit{'inventory', fresh}])! == 3
		return obj
	}
	s.apply_workers(1, [WorkerEdit{'inventory', racing}])!
	mut stale := false
	h.reload_workers() or { stale = true }
	assert stale && h.worker_revision()! == 1
	assert log.stopped == ['inventory-2']
	h.reload_workers()!
	assert h.worker_versions()! == {
		'inventory': 3
		'review':    1
	}
	assert log.stopped == ['inventory-2', 'inventory-1']
	// No plugin can replace the harness's system section.
	collision := fn [mut log] (_ Runtime) !WorkerFacet {
		return WorkerFacet{
			sections: {
				'goal': 'overwritten'
			}
			close:    fn [mut log] () ! { log.stopped << 'collision' }
		}
	}
	s.apply_workers(3, [WorkerEdit{'review', collision}])!
	mut refused := false
	h.reload_workers() or { refused = true }
	assert refused && h.worker_revision()! == 3
	assert log.stopped.last() == 'collision'
	h.respond(['ok'])!
	h.ask('Check')!
	assert h.sections()!['goal'] == 'ship'
}

fn test_cleanup_failure_releases_all_objects_and_private_tree() ! {
	mut log := &EditRecorder{}
	s := log.server()!
	defer { s.close() or {} }
	failing := fn [mut log] (_ Runtime) !WorkerFacet {
		return WorkerFacet{
			close: fn [mut log] () ! {
				log.stopped << 'broken'
				return error('private cleanup text')
			}
		}
	}
	s.apply_workers(1, [WorkerEdit{'review', failing}])!
	h := test_harness(s, HarnessOptions{ plugins: ['suite'] })!
	mut reported := false
	h.close() or { reported = err.msg() == failed_stop }
	assert reported && !os.exists(h.dirs.root)
	assert log.stopped == ['broken', 'inventory-1']
	h.close()!
	assert log.stopped.len == 2
}

fn test_worker_control_report_retains_failed_revision_until_recovery() ! {
	mut log := &EditRecorder{}
	server := log.server()!
	defer { server.close() or {} }
	h := test_harness(server, HarnessOptions{plugins:['suite']})!
	initial := h.worker_report()!
	assert initial.status.kind == 'none' && initial.running == initial.offered
	assert initial.failed.len == 0 && 'other' !in initial.offered
	server.apply_workers(1, [
		WorkerEdit{'inventory', log.prepare('inventory',2)},
		WorkerEdit{'review', log.prepare('review',2)},
		WorkerEdit{'other', log.prepare('other',2)},
	])!
	preview := h.worker_report()!
	assert preview.status.kind == 'changed' && preview.status.count == 2
	assert preview.status.changes.map(it.plugin) == ['inventory','review']
	log.refuse = 'inventory'
	mut refused := false
	h.reload_workers() or { refused = err is WorkerFailure }
	assert refused
	failed := h.worker_report()!
	assert failed.status.kind == 'failed' && failed.status.count == 1
	assert failed.failed == {'inventory': 2}
	assert failed.running == {'inventory': 1, 'review': 2}
	assert failed.offered == {'inventory': 2, 'review': 2}
	assert failed.status.rows[0].kind == 'failed' && failed.status.rows[0].since
	assert failed.status.rows[1].kind == 'loaded'
	assert failed.status.changes.map(it.plugin) == ['inventory']
	assert !failed.str().contains('private failure details')
	mut detached := failed.failed.clone()
	detached.clear()
	server.apply_workers(2, [WorkerEdit{'inventory', log.prepare('inventory',3)}])!
	newer := h.worker_report()!
	assert newer.failed['inventory'] == 2 && newer.offered['inventory'] == 3
	assert newer.status.kind == 'failed' && newer.running['inventory'] == 1
	log.refuse = ''
	h.reload_workers()!
	h.restart()!
	restored := h.worker_report()!
	assert restored.failed.len == 0 && restored.running == restored.offered
	assert restored.running['inventory'] == 3 && restored.status.kind == 'none'
	h.close()!
	if _ := h.worker_report() { assert false }
}
