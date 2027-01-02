module durable

import hashish.internal.model
import hashish.internal.storage
import os
import rand

@[heap]
struct FileSwitchProbe {
mut:
	reader    i64 = 1
	editor    i64 = 2
	admin     i64 = 3
	remaining int = -1
}

fn (mut q FileSwitchProbe) authorize(who string, product string, right string) i64 {
	if who != model.sha('casey') || product !in ['orders', 'sales'] { return 0 }
	if right == 'read' { return q.reader }
	if right == 'edit' { return q.editor }
	if right == 'policy' {
		if q.remaining == 0 { return 0 }
		if q.remaining > 0 { q.remaining-- }
		return q.admin
	}
	return 0
}

fn test_mcp_policy_provision_lock_reload_and_compare_write() ! {
	root := os.join_path(os.temp_dir(), 'file-switches-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut q := &FileSwitchProbe{}
	who := model.sha('casey')
	if _ := open_mcp_file_policy(root, who, 'orders', false, q.authorize) {
		assert false
	}
	if _ := open_mcp_file_policy(root, model.sha('other'), 'orders', true, q.authorize) {
		assert false
	}
	first := open_mcp_file_policy(root, who, 'orders', true, q.authorize)!
	second := open_mcp_file_policy(root, who, 'orders', false, q.authorize)!
	sales := open_mcp_file_policy(root, who, 'sales', true, q.authorize)!
	start := first.read()!
	assert start.machine_file && !start.project_file && !start.locked
	next := first.edit(start.revision, '{"projectFile":true}')!
	assert next.project_file && next.machine_file && next.revision != start.revision
	if _ := second.edit(start.revision, '{"machineFile":false}') {
		assert false
	}
	assert second.read()! == next
	assert !sales.read()!.project_file
	assert second.edit(next.revision, '{"projectFile":true}')! == next
	locked := first.apply(next.revision, '{"value":{"machineFile":false},"lock":true}')!
	assert locked.locked && !locked.machine_file && locked.project_file
	reopened := open_mcp_file_policy(root, who, 'orders', false, q.authorize)!
	assert reopened.read()! == locked
	if _ := open_mcp_file_policy(root, who, 'orders', true, q.authorize) {
		assert false
	}
	if _ := second.edit(locked.revision, '{"machineFile":true}') {
		assert false
	}
	if _ := first.edit(locked.revision, '{"projectFile":false}') {
		assert false
	}
	assert first.edit(locked.revision, '{"machineFile":false}')! == locked
	assert first.read()! == locked
	q.remaining = 2
	if _ := reopened.apply(locked.revision, '{"value":{"machineFile":true},"lock":true}') {
		assert false
	}
	q.remaining = -1
	assert reopened.read()! == locked
	q.admin = 0
	if _ := reopened.apply(locked.revision, '{"value":{},"lock":false}') {
		assert false
	}
	q.admin = 7
	on := reopened.apply(locked.revision, '{"value":{"machineFile":true},"lock":true}')!
	assert on.locked && on.machine_file && second.read()! == on
	again := first.apply(on.revision, '{"value":{},"lock":false}')!
	assert !again.locked && again.revision != next.revision
	q.editor = 0
	if _ := first.edit(again.revision, '{"machineFile":false}') {
		assert false
	}
	q.reader = 0
	if _ := second.read() {
		assert false
	}
	q.reader = 11
	assert second.read()!.grant == 11
	println('PASS defaults, partial write, product isolation, stale handle, lock, reopen, rollback and re-enable')
}

fn test_mcp_policy_refuses_malformed_and_tampered_state() ! {
	root := os.join_path(os.temp_dir(), 'switch-guard-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut q := &FileSwitchProbe{}
	policy := open_mcp_file_policy(root, model.sha('casey'), 'orders', true, q.authorize)!
	state := policy.read()!
	for patch in ['{"machineFile":true,"machineFile":false}', '{"projectFile":null}', '[]',
		'{"machineFile":1}', '{"lock":false}', '{"projectFile":"private"}', '{"other":false}',
		'{}', '['.repeat(300)] {
		if _ := policy.edit(state.revision, patch) {
			assert false
		}
	}
	for text in ['{}', '{"lock":false}', '{"value":null,"lock":true}',
		'{"value":{"projectFile":1},"lock":false}', '{"value":{},"lock":"yes"}',
		'{"lock":true,"extra":1,"value":{}}'] {
		if _ := policy.apply(state.revision, text) {
			assert false
		}
	}
	assert policy.read()! == state
	mut db := storage.private_sqlite_writer(root, mcp_switch_db)!
	db.exec('UPDATE file_switches SET locked=1')!
	db.close()
	if _ := policy.read() {
		assert false
	}
	if _ := policy.edit(state.revision, '{"machineFile":false}') {
		assert false
	}
	println('PASS invalid switches, duplicate keys and corrupt rows fail closed')
}

fn test_file_policy_only_committed_changes_notify_live_sessions() ! {
	root := os.join_path(os.temp_dir(), 'policy-events-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut q := &FileSwitchProbe{}
	policy := open_mcp_file_policy(root, model.sha('casey'), 'orders', true, q.authorize)!
	before := policy.read()!
	mut events := chan string{cap: 8}
	first := policy.on_change(fn [policy, events] () {
		published := policy.read() or { panic(err) }
		events <- published.revision
	})!
	other := policy.on_change(fn [events] () { events <- 'other' })!
	policy.edit(before.revision, '{"machineFile":true}')!
	if _ := policy.edit('expired', '{"machineFile":false}') {
		assert false
	}
	assert events.len == 0
	q.remaining = 2
	if _ := policy.apply(before.revision, '{"value":{},"lock":true}') {
		assert false
	}
	q.remaining = -1
	assert events.len == 0
	written := policy.edit(before.revision, '{"projectFile":true}')!
	assert events.len == 2
	seen := [<-events, <-events]
	assert 'other' in seen && written.revision in seen
	policy.unsubscribe(other)
	policy.unsubscribe(other)
	locked := policy.apply(written.revision, '{"value":{},"lock":true}')!
	assert events.len == 1
	event := <-events
	assert event == locked.revision
	policy.unsubscribe(first)
	policy.apply(locked.revision, '{"value":{},"lock":false}')!
	assert events.len == 0
	println('PASS committed-only listener notifications, readback at commit, unsubscribe and rollback silence')
}
