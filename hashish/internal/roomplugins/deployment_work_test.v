module roomplugins

import hashish.internal.model
import hashish.internal.storage
import json2
import os
import rand

@[heap]
struct WorkHost {
mut:
	grant i64 = 1
	calls []string
}

fn (mut w WorkHost) open_work(root string, product string) !PluginDeployment {
	manifest := '{"name":"team.worker","title":"Work","version":"1","description":"Session"}'
	inventory := model.encode({
		'plugins':  json2.Any([json2.Any({
			'plugin':   json2.Any('worker')
			'root':     'local'
			'base':     false
			'approved': true
			'single':   false
			'manifest': manifest
			'facets':   json2.Any({
				'worker': json2.Any(model.sha('v1'))
			})
		})])
		'problems': []json2.Any{}
	})
	return plugin_deployment(root, product, model.sha('owner'), fn [mut w] () i64 {
		return w.grant
	}, fn [mut w] (request string) !string {
		data := source_body(request)!
		assert source_kind(data) == 'worker'
		w.calls << source_text(data, 'session')
		return '{"failed":[]}'
	}, inventory)!
}

fn test_work_checkpoints_recover_the_authorized_product_only() ! {
	root := os.join_path(os.temp_dir(), 'vroom-work-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut host := &WorkHost{}
	original := host.open_work(root, 'payments')!
	defer { original.close() }
	for session in ['active', 'archived', 'wake', 'busy', 'idle'] {
		worker := original.start_worker(session)!
		assert worker.report(WorkReport{ seq: 1 })!.kind == 'sendWhole'
		report := WorkReport{
			whole:   true
			seq:     5
			busy:    int(session == 'busy')
			active:  session in ['active', 'archived']
			wake_at: if session == 'wake' { i64(42) } else { i64(0) }
		}
		assert worker.report(report)!.kind == 'applied'
		assert worker.report(report)! == WorkReply{'behind', 5}
		assert worker.report(WorkReport{ seq: 7, busy: 9 })!.kind == 'sendWhole'
		assert original.session_work(session)!.seq == 5
	}
	held := original.start_worker('retired')!
	assert held.report(WorkReport{ whole: true, seq: 1, active: true })!.kind == 'applied'
	allow := fn (_ string) bool { return true }
	if _ := original.forget_session('retired', allow) {
		assert false
	}
	stopped := original.stop_worker('retired', held.incarnation)!
	assert held.report(WorkReport{ seq: 2 })!.kind == 'stale'
	assert stopped.report(WorkReport{ seq: 2 })!.kind == 'stale'
	fresh := original.start_worker('retired')!
	assert fresh.report(WorkReport{ seq: 2 })!.kind == 'sendWhole'
	assert held.report(WorkReport{ whole: true, seq: 2 })!.kind == 'stale'
	original.stop_worker('retired', fresh.incarnation)!
	check := chan bool{cap: 2}
	check <- true
	check <- false
	if _ := original.forget_session('retired', fn [check] (_ string) bool {
		value := <-check
		return value
	}) {
		assert false
	}
	assert original.session_work('retired')!.active
	original.forget_session('retired', allow)!
	assert original.session_work('retired')!.seq == 0
	if _ := host.open_work(root, 'another') {
		assert false
	}
	host.calls.clear()
	reopened := host.open_work(root, 'payments')!
	defer { reopened.close() }
	if _ := original.session_work('active') {
		assert false
	}
	if _ := held.report(WorkReport{ whole: true, seq: 9 }) {
		assert false
	}
	eligible := fn (name string) bool { return name != 'archived' }
	ready := reopened.resume_workers(eligible)!
	assert host.calls == ['active', 'busy', 'wake']
	assert ready.map(it.session_id()) == host.calls
	assert reopened.resume_workers(eligible)!.len == 0
	assert reopened.session_work('archived')!.pending()
	for notice in ready {
		notice.publish()!
		assert notice.report(WorkReport{ seq: 6 })!.kind == 'sendWhole'
		assert notice.report(WorkReport{ whole: true, seq: 1 })!.kind == 'applied'
		assert !reopened.session_work(notice.session_id())!.pending()
	}
	host.grant = 0
	if _ := ready[0].report(WorkReport{ seq: 2, active: true }) {
		assert false
	}
	if _ := reopened.resume_workers(allow) {
		assert false
	}
	if _ := reopened.session_work('active') {
		assert false
	}
	assert host.calls.len == 3
	println('Product recovery resumed busy, runnable and scheduled workers once. Blocked archived, idle, retired, superseded and revoked workers.')
}

fn test_work_migration_preserves_rollout_and_damaged_snapshot_starts_nothing() ! {
	root := os.join_path(os.temp_dir(), 'vroom-work-upgrade-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut host := &WorkHost{}
	h := host.open_work(root, 'payments')!
	h.apply(1, '', '')!
	saved := h.state.journal
	h.close()
	// Build a private legacy journal with the original checked schema.
	mut old := storage.private_sqlite_writer(root, deployment_file)!
	old.exec('DROP TABLE web_forms; DROP TABLE session_links; DROP TABLE session_history; DROP TABLE session_data; DROP TABLE session_work; PRAGMA user_version=1;')!
	old.close()
	next := host.open_work(root, 'payments')!
	assert next.state.journal.record == saved.record && next.state.journal.term == saved.term + 1
	for id in ['a', 'z'] {
		worker := next.start_worker(id)!
		worker.report(WorkReport{ whole: true, seq: 1, busy: 1 })!
	}
	next.close()
	mut broken := storage.private_sqlite_writer(root, deployment_file)!
	broken.exec("UPDATE session_work SET work='{}' WHERE session='z'")!
	broken.close()
	host.calls.clear()
	resumed := host.open_work(root, 'payments')!
	defer { resumed.close() }
	if _ := resumed.resume_workers(fn (_ string) bool { return true }) {
		assert false
	}
	assert host.calls.len == 0
	assert resumed.session_work('a')!.busy == 1
	if _ := resumed.session_work('z') {
		assert false
	}
	println('Migrated a version-one rollout journal. A damaged final row prevented all resume mounts.')
}

fn test_work_resumes_in_batches_when_exit_notices_are_pending() ! {
	root := os.join_path(os.temp_dir(), 'vroom-work-capacity-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut host := &WorkHost{}
	base := host.open_work(root, 'payments')!
	for id in ['a', 'b'] {
		worker := base.start_worker(id)!
		worker.report(WorkReport{ whole: true, seq: 1, active: true })!
	}
	base.close()
	h := host.open_work(root, 'payments')!
	defer { h.close() }
	mut first := i64(0)
	for i in 0 .. 255 {
		w := h.start_worker('occupied-' + i.str())!
		if i == 0 { first = w.incarnation }
	}
	host.calls.clear()
	allow := fn (_ string) bool { return true }
	started := h.resume_workers(allow)!
	assert started.map(it.session_id()) == ['a']
	stopped := h.stop_worker('occupied-0', first)!
	assert h.resume_workers(allow)!.len == 0
	assert h.session_work('b')!.pending()
	stopped.publish()!
	assert h.resume_workers(allow)!.map(it.session_id()) == ['b']
	assert host.calls == ['a', 'b']
	assert h.resume_workers(allow)!.len == 0
	println('Returned the last available worker handle. Resumed the waiting session once the exit released a slot.')
}
