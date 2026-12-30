module roomplugins

import hashish.internal.model
import hashish.internal.storage
import os
import rand
import time

const integrity_default = '{"model":null,"location":{"machine":"local","folder":"/src"},"standIn":""}'
const integrity_whole = '{"kind":"whole","seq":1,"run":{"kind":"idle"},"busy":1,"conversations":[{"conversation":"2","name":"temporary","run":{"kind":"idle"},"lastActivityAt":10,"model":null,"location":null}],"lastMessageAt":10,"answeredAt":0,"wakeAt":null,"active":false}'

@[heap]
struct IntegrityOwner {
mut:
	grant i64 = 1
	calls int
}

fn (mut host IntegrityOwner) deploy(root string, product string) !PluginDeployment {
	return plugin_deployment(root, product, model.sha('owner'), fn [mut host] () i64 {
		return host.grant
	}, fn (_ string) !string { return '{"failed":[]}' }, '{"plugins":[],"problems":[]}')!
}

fn test_session_owner_rolls_back_a_lost_grant_and_late_removal_veto() ! {
	root := os.join_path(os.temp_dir(), 'vroom-owner-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut host := &IntegrityOwner{}
	h := host.deploy(root, 'payments')!
	defer { h.close() }
	h.edit_session('one', 'a1', 'insert', integrity_default, '', 1)!
	if _ := host.deploy(root, 'research') {
		assert false
	}
	mut wrong := false
	h.edit_session('one', 'wrong', 'setModel', '{"model":null}', '', 2) or { wrong = err.msg() == owner_forbidden }
	assert wrong
	h.edit_session('one', 'a1', 'remember', '{"location":{"machine":"local","folder":"/src"}}', 'ann', 2)!
	assert h.recent_folders('ann', 'local')! == ['/src']
	assert h.recent_folders('other', 'local')!.len == 0
	assert h.recent_folders('ann', 'different')!.len == 0
	worker := h.start_worker('one')!
	assert worker.report_session(integrity_whole)!.kind == 'applied'
	h.edit_session('one', 'a1', 'moveLocation', '{"conversation":"2","location":{"machine":"cloud","folder":"/git"}}', '', 3)!
	saved := h.session_details('one')!
	links := h.session_references('settingChoices.byMachine', ['cloud'])!
	assert links != '[]'
	mut denied := false
	if _ := worker.report_session_if('{"kind":"changes","seq":2,"ended":["2"],"busy":0}', fn [mut host] () bool {
		host.calls++
		if host.calls == 2 { host.grant++ }
		return true
	}) {
		assert false
	} else {
		denied = err.msg() == owner_forbidden
	}
	assert denied && host.calls == 2
	if _ := h.session_details('one') {
		assert false
	}
	next := host.deploy(root, 'payments')!
	defer { next.close() }
	assert next.session_details('one')! == saved
	assert next.session_references('settingChoices.byMachine', ['cloud'])! == links
	assert next.session_work('one')!.seq == 1
	ready := next.resume_workers(fn (_ string) bool { return true })!
	assert ready.len == 1
	assert ready[0].report_session('{"kind":"changes","seq":2}')!.kind == 'sendWhole'
	if _ := worker.report_session(integrity_whole) {
		assert false
	}
	next.stop_worker('one', ready[0].incarnation)!
	host.calls = 0
	mut refused := false
	next.forget_session('one', fn [mut host] (_ string) bool {
		host.calls++
		return host.calls == 1
	}) or { refused = true }
	assert refused && host.calls == 2
	assert next.session_details('one')! == saved
	assert next.session_references('settingChoices.byMachine', ['cloud'])! == links
	next.forget_session('one', fn (_ string) bool { return true })!
	assert next.session_details('one')! == 'null'
	assert next.session_work('one')! == SessionWork{}
	assert next.session_references('settingChoices.byMachine', ['cloud'])! == '[]'
	assert next.recent_folders('ann', 'local')! == ['/src']
	println('Revocation and a second removal veto rolled back work, observations, choices and references. Confirmed removal retained private history.')
}

fn test_session_rejects_ambiguous_and_privileged_worker_inputs() ! {
	root := os.join_path(os.temp_dir(), 'vroom-isolation-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut host := &IntegrityOwner{}
	h := host.deploy(root, 'payments')!
	defer { h.close() }
	h.edit_session('one', 'a1', 'insert', integrity_default, '', 1)!
	w := h.start_worker('one')!
	if _ := w.report(WorkReport{ seq: 1, whole: true }) {
		assert false
	}
	assert w.report_session(integrity_whole)!.kind == 'applied'
	saved := h.session_details('one')!
	for invalid in ['"settings":{}', '"tools":["shell"]', '"agentThing":"other"', '"session":"two"',
		'"incarnation":"x"', '"seq":3', '"busy":1.5', '"busy":2147483648', '"busy":-1',
		'"run":{"kind":"idle","reason":"ok"}', '"wakeAt":"0"', '"active":1', '"conversations":{}',
		'"ended":["2","2"]', '"ended":[0]', '"conversations":[{}]'] {
		if _ := w.report_session('{"kind":"changes","seq":2,' + invalid + '}') {
			assert false, invalid
		}
	}
	if _ := w.report_session('{"kind":"whole","seq":2}') {
		assert false
	}
	for invalid in ['{"model":null,"person":"ann"}', '{"model":null,"model":null}', '{"model":true}'] {
		mut refused := false
		h.edit_session('one', 'a1', 'setModel', invalid, '', 3) or { refused = true }
		assert refused
	}
	assert h.session_details('one')! == saved
	assert w.report_session('{"kind":"changes","seq":2,"ended":["2"]}')!.kind == 'applied'
	assert !h.session_details('one')!.contains('temporary')
	println('Rejected malformed and privileged worker inputs before accepting the next valid change.')
}

fn test_session_migrates_v2_and_rejects_corruption_before_resuming() ! {
	root := os.join_path(os.temp_dir(), 'vroom-upgrade-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut host := &IntegrityOwner{}
	old := host.deploy(root, 'payments')!
	old.start_worker('a')!.report(WorkReport{ whole: true, seq: 4, active: true })!
	old.close()
	mut db := storage.private_sqlite_writer(root, deployment_file)!
	db.exec('DROP TABLE web_forms; DROP TABLE session_data; DROP TABLE session_links; DROP TABLE session_history; PRAGMA user_version=2;')!
	db.close()
	next := host.deploy(root, 'payments')!
	defer { next.close() }
	assert next.session_work('a')!.seq == 4
	next.edit_session('z', 'a2', 'insert', integrity_default, '', 2)!
	next.start_worker('z')!.report_session(integrity_whole)!
	next.close()
	mut broken := storage.private_sqlite_writer(root, deployment_file)!
	broken.exec("UPDATE session_data SET roster='{}' WHERE session='z'; UPDATE session_links SET checksum='bad' WHERE session='z';")!
	broken.close()
	fresh := host.deploy(root, 'payments')!
	defer { fresh.close() }
	if _ := fresh.session_details('z') {
		assert false
	}
	if _ := fresh.session_references('agentChoices.byMachine', ['local']) {
		assert false
	}
	if _ := fresh.resume_workers(fn (_ string) bool { return true }) {
		assert false
	}
	assert fresh.state.workers.len == 0
	assert fresh.session_work('a')!.active
	mut schema := storage.private_sqlite_writer(root, deployment_file)!
	schema.exec('DROP INDEX session_machine; CREATE INDEX session_machine ON session_links(agent);')!
	schema.close()
	if _ := host.deploy(root, 'payments') {
		assert false
	}
	println('Preserved a version-two checkpoint. Corrupt state blocked all resumes and a replacement index blocked boot.')
}

fn test_session_transaction_timings() ! {
	root := os.join_path(os.temp_dir(), 'vroom-cost-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut host := &IntegrityOwner{}
	h := host.deploy(root, 'payments')!
	defer { h.close() }
	h.edit_session('one', 'a1', 'insert', integrity_default, '', 1)!
	w := h.start_worker('one')!
	w.report_session(integrity_whole)!
	mut timer := time.new_stopwatch()
	for i in 2 .. 102 {
		assert w.report_session('{"kind":"changes","seq":${i},"lastMessageAt":${i}}')!.kind == 'applied'
	}
	commits := timer.elapsed().microseconds()
	timer.restart()
	for _ in 0 .. 100 {
		assert h.session_details('one')!.contains('"seq":101')
	}
	reads := timer.elapsed().microseconds()
	timer.restart()
	for _ in 0 .. 100 {
		assert h.session_references('agentChoices.byMachine', ['local'])!.contains('a1')
	}
	queries := timer.elapsed().microseconds()
	println('Session microseconds per 100 operations: commits ${commits}, snapshots ${reads}, references ${queries}.')
}
