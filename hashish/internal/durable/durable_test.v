module durable

import hashish.internal.model { encode, field, parse_json, sha, str_field }
import json2
import os
import rand

fn sample_root() string {
	return os.join_path(os.temp_dir(), 'hashish-durable-' + rand.uuid_v4())
}

fn person(user string) string {
	return 'mapper@' + sha(user)
}

fn edit(id string, revision int, action string) map[string]json2.Any {
	mut args := {
		'id': json2.Any(id)
		'revision': json2.Any(revision)
		'action': json2.Any(action)
		'requestId': json2.Any(rand.uuid_v4())
	}
	match action {
		'create', 'rename', 'fork' { args['title'] = 'Vroom ' + action }
		'message' { args['message'] = 'Delivery date?\n📦' }
		'pin', 'unpin', 'submit' {
			args['target'] = 'component:Queue'
			if action != 'unpin' { args['hash'] = sha('queue') }
			if action == 'submit' { args['skill'] = 'brief' }
		}
		else {}
	}
	return args
}

fn deny(root string, args map[string]json2.Any) {
	if _ := apply(root, 'shop', person('a'), args) { assert false, 'Unexpectedly accepted request' }
}

fn create(root string) !string {
	id := rand.uuid_v4()
	apply(root, 'shop', person('a'), edit(id, 0, 'create'))!
	return id
}

fn test_transcript_idempotency_and_revision_conflicts() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	assert list(root, 'shop')!.len == 0
	assert !os.exists(root)
	id := rand.uuid_v4()
	a := person('a')
	b := person('b')
	start := edit(id, 0, 'create')
	first := apply(root, 'shop', a, start)!
	message := edit(id, 1, 'message')
	posted := apply(root, 'shop', b, message)!
	assert posted.as_map()['revision']!.int() == 2
	assert apply(root, 'shop', a, start)! == first
	assert apply(root, 'shop', b, parse_json(encode(message))!.as_map())! == posted
	assert field(message, 'revision').int() == 1 && 'actor' !in message
	deny(root, message)
	deny(root, edit(id, 1, 'message'))
	mut changed := message.clone()
	changed['message'] = 'Changed'
	if _ := apply(root, 'shop', b, changed) { assert false, 'Reused request for a different message' }
	changed['revision'] = 2
	if _ := apply(root, 'shop', b, changed) { assert false, 'Reused request at current head' }
	room := read(root, 'shop', id)!.as_map()
	entries := field(room, 'entries').as_array()
	assert entries.len == 2 && str_field(entries[1].as_map(), 'actor') == b
	assert str_field(entries[1].as_map(), 'message') == str_field(message, 'message')
	assert field(room, 'messageCount').int() == 1 && field(room, 'resetRevision').int() == 0
	assert field(room, 'pins').as_array().len == 0
	summaries := list(root, 'shop')!
	assert summaries.len == 1 && !encode(summaries).contains('Delivery date')
	assert watch(root, 'shop', id, 0, 1)! == entries[..1]
	assert watch(root, 'shop', id, 1, 10)! == entries[1..]
	assert watch(root, 'shop', id, 2, 10)!.len == 0
	if _ := watch(root, 'shop', id, 3, 10) { assert false }
	if _ := read(root, 'other', id) { assert false }
	assert list(root, 'other')!.len == 0
	apply(root, 'other', a, start)!
	assert read(root, 'other', id)!.as_map()['revision']!.int() == 1
}

fn test_request_validation_is_fail_closed() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	for bad in ['', '@' + sha('a'), 'mapper@attacker', 'A@' + sha('a')] {
		if _ := apply(root, 'shop', bad, edit(id, 0, 'create')) { assert false }
	}
	for bad in [' ', '⚙'.repeat(54), 'first\nsecond', 'Bearer aaa.bbb.ccc'] {
		mut args := edit(id, 0, 'create')
		args['title'] = bad
		deny(root, args)
	}
	for bad in ['-1', '1.5', '4294967296', '9223372036854775808', 'true', 'null', '"0"'] {
		mut args := edit(id, 0, 'create')
		args['revision'] = parse_json(bad)!
		deny(root, args)
	}
	for key in ['requestId', 'id', 'product', 'actor', 'at', 'result'] {
		mut args := edit(id, 0, 'create')
		args[key] = 'arbitrary'
		deny(root, args)
	}
	assert !os.exists(root)
	apply(root, 'shop', person('a'), edit(id, 0, 'create'))!
	for bad in ['', ' \r\t ', 'a'.repeat(4097), 'a\x00b', 'Bearer aaa.bbb.ccc'] {
		mut args := edit(id, 1, 'message')
		args['message'] = bad
		deny(root, args)
	}
	for op in ['create','restore','unknown','unpin','submit','abort','complete'] {
		deny(root, edit(id, 1, op))
	}
	assert read(root, 'shop', id)!.as_map()['revision']!.int() == 1
}

fn test_pin_archive_reset_and_historical_fork() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	a := person('a')
	for i, op in ['pin','message','archive'] {
		apply(root, 'shop', a, edit(id, i + 1, op))!
	}
	for op in ['message','pin','reset','archive','rename'] { deny(root, edit(id, 4, op)) }
	apply(root, 'shop', a, edit(id, 4, 'restore'))!
	mut repin := edit(id, 5, 'pin')
	repin['hash'] = sha('new')
	apply(root, 'shop', a, repin)!
	state := read(root, 'shop', id)!.as_map()
	assert field(state, 'pinCount').int() == 1
	assert str_field(field(state, 'pins').as_array()[0].as_map(), 'hash') == sha('new')
	for i, op in ['unpin','rename','reset'] {
		apply(root, 'shop', a, edit(id, i + 6, op))!
	}
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'resetRevision').int() == 9 && field(room, 'messageCount').int() == 0
	assert field(room, 'pins').as_array().len == 0 && field(room, 'entries').as_array().len == 9
	assert str_field(room, 'title') == 'Vroom rename'
	child := rand.uuid_v4()
	mut branch := edit(child, 0, 'fork')
	branch['sourceId'] = id
	branch['sourceRevision'] = 10
	deny(root, branch)
	branch['sourceRevision'] = 3
	if _ := apply(root, 'other', a, branch) { assert false }
	apply(root, 'shop', a, branch)!
	forked := read(root, 'shop', child)!.as_map()
	assert field(forked, 'messageCount').int() == 1
	assert str_field(field(forked, 'pins').as_array()[0].as_map(), 'hash') == sha('queue')
	entries := field(forked, 'entries').as_array()
	assert entries.len == 4 && entries[2].as_map()['inherited']!.bool()
	assert str_field(entries[2].as_map(), 'sourceId') == id
	assert field(forked, 'revision').int() == 1
	assert watch(root, 'shop', child, 0, 100)!.len == 1
	assert list(root, 'shop')!.len == 2
	apply(root, 'shop', a, edit(id, 9, 'message'))!
	assert read(root, 'shop', child)!.as_map() == forked
	branch['id'] = rand.uuid_v4()
	branch['sourceRevision'] = 10
	apply(root, 'shop', a, branch)!
	after := read(root, 'shop', str_field(branch, 'id'))!.as_map()
	assert field(after, 'entries').as_array().len == 2 && field(after, 'pinCount').int() == 0
}

fn outcome() map[string]json2.Any {
	return {
		'digest':        json2.Any(sha('packet'))
		'evidenceCount': json2.Any(3)
		'bytes':         json2.Any(4128)
		'omitted':       json2.Any(0)
	}
}

fn test_task_leases_are_scoped_recoverable_and_redacted() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	a := person('a')
	b := person('b')
	id := create(root)!
	args := edit(id, 1, 'submit')
	first := submit(root, 'shop', a, args)!
	task_id := str_field(first.as_map(), 'taskId')
	assert task_id == str_field(args, 'requestId')
	if _ := claim(root, 'shop', b, id, task_id) { assert false }
	if _ := claim(root, 'other', a, id, task_id) { assert false }
	claimed := checkpoint(root, 'shop', a, id, task_id, .claim, '', {}, false, 1000)!.as_map()
	assert field(claimed, 'attempt').int() == 1
	lease := str_field(claimed, 'lease')
	assert lease != ''
	assert !encode(read(root, 'shop', id)!).contains(lease)
	assert !encode(watch(root, 'shop', id, 0, 10)!).contains(lease)
	if _ := checkpoint(root, 'shop', a, id, task_id, .claim, '', {}, false, 30999) { assert false }
	if _ := checkpoint(root, 'shop', a, id, task_id, .complete, lease, outcome(), false, 31000) { assert false }
	// A crash left the first lease behind. A new worker takes over at expiry.
	second := claim(root, 'shop', a, id, task_id)!.as_map()
	assert field(second, 'attempt').int() == 2
	current := str_field(second, 'lease')
	assert current != lease
	if _ := complete(root, 'shop', a, id, task_id, lease, outcome()) { assert false }
	if _ := complete(root, 'shop', b, id, task_id, current, outcome()) { assert false }
	mut injected := outcome()
	injected['output'] = 'raw data'
	if _ := complete(root, 'shop', a, id, task_id, current, injected) { assert false }
	// An unrelated edit advances the revision without losing the task.
	apply(root, 'shop', b, edit(id, 4, 'message'))!
	finished := complete(root, 'shop', a, id, task_id, current, outcome())!.as_map()
	assert str_field(finished, 'status') == 'completed'
	assert field(finished, 'result').as_map() == outcome()
	assert 'lease' !in finished
	assert submit(root, 'shop', a, args)! == first
	assert str_field(claim(root, 'shop', a, id, task_id)!.as_map(), 'status') == 'completed'
	if _ := claim(root, 'shop', b, id, task_id) { assert false }
	if _ := fail(root, 'shop', a, id, task_id, current, true) { assert false }
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'activeTasks').int() == 0
	assert field(room, 'revision').int() == 6
	assert field(room, 'tasks').as_array().len == 1
	assert field(room, 'entries').as_array().map(str_field(it.as_map(), 'action')) == [
		'create','submit','claim','claim','message','complete',
	]
	assert !encode(room).contains(current)
}

fn test_interrupted_and_retryable_work_has_a_durable_attempt_limit() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	a := person('a')
	for reason in ['retry_limit', 'restart_limit', 'declined'] {
		id := create(root)!
		args := edit(id, 1, 'submit')
		task_id := str_field(submit(root, 'shop', a, args)!.as_map(), 'taskId')
		deny(root, edit(id, 2, 'archive'))
		deny(root, edit(id, 2, 'reset'))
		for i in 1 .. 4 {
			now := i64(i) * 30000
			task := checkpoint(root, 'shop', a, id, task_id, .claim, '', {}, false, now)!.as_map()
			assert field(task, 'attempt').int() == i && str_field(task, 'status') == 'running'
			if reason == 'restart_limit' { continue }
			response := checkpoint(root, 'shop', a, id, task_id, .fail,
				str_field(task, 'lease'), {}, reason != 'declined', now + 5)!.as_map()
			if reason == 'declined' { break }
			if i < 3 { assert str_field(response, 'status') == 'pending' }
		}
		finished := claim(root, 'shop', a, id, task_id)!.as_map()
		assert str_field(finished, 'status') == 'failed'
		assert str_field(finished, 'reason') == reason
		assert 'lease' !in finished
		assert field(finished, 'attempt').int() == if reason == 'declined' { 1 } else { 3 }
		room := read(root, 'shop', id)!.as_map()
		assert field(room, 'activeTasks').int() == 0
		apply(root, 'shop', a, edit(id, field(room, 'revision').int(), 'archive'))!
	}
}

fn test_abort_fences_late_completion_without_reissuing_work() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	a := person('a')
	id := create(root)!
	args := edit(id, 1, 'submit')
	task_id := str_field(submit(root, 'shop', a, args)!.as_map(), 'taskId')
	lease := str_field(claim(root, 'shop', a, id, task_id)!.as_map(), 'lease')
	mut cancel := edit(id, 3, 'abort')
	cancel['taskId'] = task_id
	if _ := abort(root, 'shop', person('b'), cancel) { assert false }
	receipt_data := abort(root, 'shop', a, cancel)!
	assert abort(root, 'shop', a, cancel)! == receipt_data
	if _ := complete(root, 'shop', a, id, task_id, lease, outcome()) { assert false }
	assert str_field(claim(root, 'shop', a, id, task_id)!.as_map(), 'status') == 'aborted'
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'activeTasks').int() == 0 && field(room, 'revision').int() == 4
}

fn write_in_parallel(root string, args map[string]json2.Any) string {
	value := apply(root, 'shop', person('a'), args) or { return err.msg() }
	return encode(value)
}

fn claim_in_parallel(root string, id string, task_id string) string {
	task := claim(root, 'shop', person('a'), id, task_id) or { return err.msg() }
	return str_field(task.as_map(), 'lease')
}

fn test_competing_writers_and_workers_share_one_revision_order() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	id := create(root)!
	request := edit(id, 1, 'message')
	first := spawn write_in_parallel(root, request)
	retry := spawn write_in_parallel(root, request)
	ack := first.wait()
	replayed := retry.wait()
	assert replayed == ack && ack == encode(apply(root, 'shop', person('a'), request)!)
	left := spawn write_in_parallel(root, edit(id, 2, 'pin'))
	right := spawn write_in_parallel(root, edit(id, 2, 'rename'))
	results := [left.wait(), right.wait()]
	assert results.count(it == 'Revision conflict') == 1
	task_id := str_field(submit(root, 'shop', person('a'), edit(id, 3, 'submit'))!.as_map(), 'taskId')
	a := spawn claim_in_parallel(root, id, task_id)
	b := spawn claim_in_parallel(root, id, task_id)
	claims := [a.wait(), b.wait()]
	assert claims.count(it == 'Vroom task unavailable') == 1
	lease := claims.filter(it != 'Vroom task unavailable')[0]
	complete(root, 'shop', person('a'), id, task_id, lease, outcome())!
	entries := watch(root, 'shop', id, 0, 100)!
	assert entries.len == 6
	assert entries.map(field(it.as_map(), 'revision').int()) == [1,2,3,4,5,6]
}

fn test_pin_limit_allows_replacing_an_existing_target_and_utf8_limits_count_bytes() ! {
	assert text_ok('🌅'.repeat(1024), 4096, true)
	assert !text_ok('🌅'.repeat(1025), 4096, true)
	mut pins := []json2.Any{}
	mut pin := edit(rand.uuid_v4(), 1, 'pin')
	for i in 0 .. 64 {
		pin['target'] = 'node:' + i.str()
		pins = edit_pins(pins, pin)!
	}
	pin['hash'] = sha('change')
	pins = edit_pins(pins, pin)!
	assert pins.len == 64 && str_field(pins.last().as_map(), 'hash') == sha('change')
	pin['target'] = 'node:64'
	if _ := edit_pins(pins, pin) { assert false, 'Room accepted a 65th target' }
}

fn test_context_compacts_only_active_messages_across_pages_and_forks() ! {
	root := sample_root()
	defer { os.rmdir_all(root) or {} }
	a := person('a')
	id := create(root)!
	for invalid in [2047, 65537] {
		if _ := read_context(root, 'shop', id, invalid) { assert false }
	}
	apply(root, 'shop', a, edit(id, 1, 'pin'))!
	for i in 0 .. 70 {
		mut note := edit(id, i + 2, 'message')
		note['message'] = 'Note ' + i.str()
		apply(root, 'shop', a, note)!
	}
	apply(root, 'shop', a, edit(id, 72, 'rename'))!
	full := read(root, 'shop', id)!.as_map()
	active := field(full, 'entries').as_array()[2..72]
	for budget in [2048, 4096, 65536] {
		view := read_context(root, 'shop', id, budget)!.as_map()
		skipped := field(view, 'omittedEntries').int()
		assert (skipped == 0) == (budget == 65536)
		assert field(view, 'pins') == field(full, 'pins')
		assert field(view, 'entries').as_array() == active[skipped..]
		assert field(view, 'revision').int() == 73
		assert 'tasks' !in view
	}
	if _ := read_context(root, 'other', id, 2048) { assert false }
	assert read(root, 'shop', id)!.as_map() == full
	// Reuse the first active message ordinal after a reset. An old branch
	// must resolve that ordinal at its frozen revision.
	apply(root, 'shop', a, edit(id, 73, 'reset'))!
	apply(root, 'shop', a, edit(id, 74, 'message'))!
	child := rand.uuid_v4()
	mut branch := edit(child, 0, 'fork')
	branch['sourceId'] = id
	branch['sourceRevision'] = 72
	apply(root, 'shop', a, branch)!
	apply(root, 'shop', a, edit(child, 1, 'message'))!
	view := read_context(root, 'shop', child, 65536)!.as_map()
	entries := field(view, 'entries').as_array()
	assert entries.len == 71 && field(view, 'omittedEntries').int() == 0
	assert str_field(entries[0].as_map(), 'message') == 'Note 0'
	assert str_field(entries[69].as_map(), 'sourceId') == id
	assert field(entries[69].as_map(), 'inherited').bool()
	assert 'inherited' !in entries.last().as_map()
	apply(root, 'shop', a, edit(child, 2, 'reset'))!
	mut big := edit(child, 3, 'message')
	big['message'] = 'x'.repeat(4096)
	apply(root, 'shop', a, big)!
	small := read_context(root, 'shop', child, 2048)!.as_map()
	assert field(small, 'entries').as_array().len == 0
	assert field(small, 'omittedEntries').int() == 1
	assert field(small, 'pins').as_array().len == 0
	assert field(read_context(root, 'shop', child, 65536)!.as_map(), 'entries').as_array().len == 1
}
