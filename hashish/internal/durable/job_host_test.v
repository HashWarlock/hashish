module durable

import hashish.internal.chord
import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import rand
import time

const job_args = '{"service":"billing"}'

fn job_tmp() !string {
	// macOS may name the parent through /var while the child sees
	// /private/var in getwd. Use the physical parent for both processes.
	root := os.join_path(os.real_path(os.temp_dir()), 'vroom-job-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn job_reference() !map[string]json2.Any {
	suite := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-jobs.json').to_string())!.as_map()
	assert str_field(suite, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return suite
}

fn job_declaration() !string {
	return encode(field(job_reference()!, 'definition'))
}

fn job_compare(actual json2.Any, id string, expected json2.Any) {
	assert render(actual, .canonical).replace(id, 'run') == render(expected, .canonical)
}

fn job_take(job JobHost, phase string) !JobInvocation {
	items := job.claim()!
	assert items.len == 1
	assert items[0].phase == phase
	return items[0]
}

// Simulate loss of the owner after the last committed change, without
// writing a clean stop. The new host reloads from SQLite alone.
fn job_interrupt(job JobHost) {
	interrupt_job_host(job)
}

fn test_job_pinned_start_reserve_finish_and_reopen() ! {
	root := job_tmp()!
	defer { os.rmdir_all(root) or {} }
	ref := job_reference()!
	declaration := job_declaration()!
	j := open_job(root, 'review', declaration)!
	defer { j.close() or {} }
	if _ := open_job(root, 'review', declaration) {
		assert false
	}
	first := j.start(job_args, 'review')!
	assert j.start('{"service":"other"}', 'review')!.id == first.id
	if _ := j.start('{"unknown":1}', 'review') {
		assert false
	} else {
		assert err.msg() == job_invalid
	}
	if _ := j.start(job_args, 'new') {
		assert false
	} else {
		assert err.msg() == job_busy
	}
	if _ := first.outcome(1) {
		assert false
	} else {
		assert err.msg() == job_waiting
	}
	assert first.promise.waiters.len == 0
	assert j.metrics()!.revision == 1
	for i, expected in field(ref, 'phases').as_array() {
		mut row := j.owner.rows[0]
		row.phase = i + 1
		job_compare(row.entry(j.owner.def)!, first.id, expected)
	}
	stages := field(ref, 'stages').as_array()
	job_compare(j.running()!, first.id, stages[0])
	work := job_take(j, 'running')!
	assert j.claim()!.len == 0
	assert !work.aborted()
	stored := chord.read(root, job_scope, j.owner.address)!
	job_compare(stored.docs['chord.jobs/' + first.id]!, first.id, field(ref, 'stored'))
	job_compare(j.running()!, first.id, stages[1])
	if _ := work.finish() {
		assert false
	}
	work.succeed('"passed"')!
	if _ := work.fail() {
		assert false
	}
	job_compare(j.running()!, first.id, stages[2])
	old := job_take(j, 'finishing')!
	if _ := first.outcome(0) {
		assert false
	}
	j.close()!
	if _ := first.outcome(0) {
		assert false
	} else {
		assert err.msg() == job_closed
	}
	reopened := open_job(root, 'review', declaration)!
	defer { reopened.close() or {} }
	if _ := old.finish() {
		assert false
	}
	job_compare(reopened.running()!, first.id, stages[3])
	pending := reopened.find(first.id)!
	last := job_take(reopened, 'finishing')!
	job_compare(last.outcome, first.id, field(ref, 'done'))
	last.finish()!
	if _ := last.finish() {
		assert false
	}
	if _ := reopened.find(first.id) {
		assert false
	}
	job_compare(reopened.running()!, first.id, stages[4])
	assert reopened.abort(first.id)! == 'terminal'
	reopened.close()!
	job_compare(pending.outcome(0)!, first.id, field(ref, 'done'))
	reader := open_job(root, 'review', declaration)!
	defer { reader.close() or {} }
	assert reader.running()!.len == 0
}

fn test_job_pinned_abandon_and_abort_precedence() ! {
	root := job_tmp()!
	defer { os.rmdir_all(root) or {} }
	ref := job_reference()!
	for mode in ['rerun', 'abandon', 'both'] {
		cancel := mode != 'abandon'
		declaration := job_declaration()!.replace('"rerun"', if mode == 'rerun' {
			'"rerun"'
		} else {
			'"abandon"'
		})
		j := open_job(root, mode, declaration)!
		handle := j.start(job_args, 'review')!
		if cancel {
			assert j.abort(handle.id)! == 'marked'
			assert j.abort(handle.id)! == 'marked'
			j.close()!
		} else {
			job_take(j, 'running')!
			job_interrupt(j)
		}
		again := open_job(root, mode, declaration)!
		defer { again.close() or {} }
		finish := job_take(again, 'finishing')!
		job_compare(finish.outcome, handle.id, field(ref, if cancel { 'aborted' } else { 'restart' }))
		finish.finish()!
	}
}

fn test_job_pinned_restart_limit_and_blocked_retirement() ! {
	root := job_tmp()!
	defer { os.rmdir_all(root) or {} }
	ref := job_reference()!
	def := job_declaration()!
	mut j := open_job(root, 'interrupted', def)!
	handle := j.start(job_args, 'review')!
	for expected in field(ref, 'restarts').as_array() {
		work := job_take(j, 'running')!
		job_interrupt(j)
		assert work.aborted()
		j = open_job(root, 'interrupted', def)!
		row := j.owner.rows[0]
		assert job_phases[row.phase] == str_field(expected.as_map(), 'phase')
		assert row.restarts == field(expected.as_map(), 'restarts').int()
	}
	end := job_take(j, 'finishing')!
	job_compare(end.outcome, handle.id, field(ref, 'limit'))
	end.finish()!
	mut reports := j.reports()!
	assert j.reports()!.len == 0
	j.close()!
	before := open_job(root, 'version', def)!
	original := before.start(job_args, 'review')!
	job_take(before, 'running')!
	job_interrupt(before)
	mut changed := field(ref, 'definition').as_map()
	changed['version'] = 2
	changed.delete('state')
	newer := open_job(root, 'version', encode(changed))!
	job_compare(newer.running()!, original.id, field(ref, 'mismatch'))
	assert newer.claim()!.len == 0
	assert newer.metrics()!.blocked == 1 && newer.metrics()!.active == 0
	assert newer.metrics()!.revision == 2
	if _ := newer.retry(original.id) {
		assert false
	}
	duplicate := newer.start(job_args, 'review')!
	assert duplicate.id == original.id
	assert newer.abort(original.id)! == 'marked'
	if _ := duplicate.outcome(0) {
		assert false
	} else {
		assert err.msg() == job_aborted
	}
	reports << newer.reports()!
	assert reports.map(str_field(it.as_map(), 'kind')) == field(ref, 'reports').as_array().map(it.str())
	assert chord.read(root, job_scope, newer.owner.address)!.docs.len == 1
	newer.close()!
	reloaded := open_job(root, 'version', def)!
	defer { reloaded.close() or {} }
	job_compare(reloaded.running()!, original.id, field(ref, 'retired'))
	assert reloaded.start(job_args, 'review')!.id != original.id
}

fn test_job_clean_stop_progress_and_stale_worker() ! {
	root := job_tmp()!
	defer { os.rmdir_all(root) or {} }
	def := job_declaration()!
	first := open_job(root, 'review', def)!
	handle := first.start(job_args, none)!
	lost := job_take(first, 'running')!
	job_interrupt(first)
	again := open_job(root, 'review', def)!
	old := job_take(again, 'running')!
	assert again.owner.rows[0].restarts == 1
	old.progress('{"n":0}')!
	assert again.owner.rows[0].restarts == 1
	if _ := old.progress('{"n":"bad"}') {
		assert false
	}
	if _ := lost.progress('{"n":22}') {
		assert false
	}
	old.progress('{"n":1}')!
	assert again.owner.rows[0].restarts == 0
	again.close()!
	assert old.aborted()
	again.close()!
	if _ := old.succeed('"bad"') {
		assert false
	}
	changed := open_job(root, 'review', def.replace('"service"', '"other"'))!
	assert changed.metrics()!.blocked == 1 && changed.claim()!.len == 0
	assert !encode(changed.running()!).contains('billing')
	changed.close()!
	reopened := open_job(root, 'review', def)!
	defer { reopened.close() or {} }
	work := job_take(reopened, 'running')!
	assert work.id == handle.id && encode(work.state) == '{"n":1}'
	assert reopened.owner.rows[0].restarts == 0
	work.fail()!
	assert str_field(reopened.reports()![0].as_map(), 'kind') == 'job_failed'
	reopened.close()!
	reader := open_job(root, 'review', def)!
	defer { reader.close() or {} }
	end := job_take(reader, 'finishing')!
	assert encode(end.outcome).contains('Vroom job failed')
	end.finish()!
}

struct JobTestClock {
mut:
	now i64 = 200
}

fn test_job_finish_retries_backoff_block_resume_and_drop() ! {
	root := job_tmp()!
	defer { os.rmdir_all(root) or {} }
	ref := job_reference()!
	def := job_declaration()!
	mut clock := &JobTestClock{}
	j := new_job_owner(root, 'review', def, fn [clock] () i64 { return clock.now })!
	handle := j.start(job_args, 'review')!
	job_take(j, 'running')!.succeed('"passed"')!
	for delay in field(ref, 'delays').as_array() {
		work := job_take(j, 'finishing')!
		assert work.retry_finish()! == delay.int()
		if _ := work.finish() {
			assert false
		}
		clock.now += delay.int() - 1
		assert j.claim()!.len == 0
		clock.now++
	}
	j.close()!
	reopened := open_job(root, 'review', def)!
	assert job_take(reopened, 'finishing')!.retry_finish()! == 0
	assert reopened.claim()!.len == 0
	assert reopened.metrics()!.blocked == 1
	job_compare(reopened.running()![0], handle.id, field(ref, 'phases').as_array()[4])
	if _ := reopened.find(handle.id)!.outcome(1) {
		assert false
	}
	reopened.close()!
	retry := open_job(root, 'review', def)!
	defer { retry.close() or {} }
	assert retry.claim()!.len == 0
	assert retry.start(job_args, 'review')!.id == handle.id
	retry.retry(handle.id)!
	assert retry.owner.rows[0].failures == 0
	work := job_take(retry, 'finishing')!
	job_compare(work.outcome, handle.id, field(ref, 'done'))
	work.finish()!
	assert retry.metrics()!.active == 0
}

fn job_concurrent_claim(j JobHost) ![]JobInvocation {
	return j.claim()!
}

fn job_wait(run JobRun) !string {
	return encode(run.outcome(5000)!)
}

fn test_job_in_memory_single_claim_abort_and_independent_waiters() ! {
	mut def := field(job_reference()!, 'definition').as_map()
	def.delete('persist')
	def.delete('state')
	j := open_job('', 'review', encode(def))!
	defer { j.close() or {} }
	for succeeded in [true, false] {
		run := j.start(job_args, none)!
		first := spawn job_concurrent_claim(j)
		second := spawn job_concurrent_claim(j)
		mut claimed := first.wait()!
		claimed << second.wait()!
		assert claimed.len == 1
		work := claimed[0]
		if _ := work.progress('{}') {
			assert false
		}
		if _ := work.succeed('{"bad":true,"bad":false}') {
			assert false
		}
		assert j.abort(run.id)! == 'marked'
		assert work.aborted()
		if succeeded { work.succeed('"passed"')! } else { work.fail()! }
		reader := spawn job_wait(run)
		duplicate := spawn job_wait(j.find(run.id)!)
		assert j.abort(run.id)! == 'marked'
		if _ := run.outcome(2) {
			assert false
		}
		job_take(j, 'finishing')!.finish()!
		answer := reader.wait()!
		also := duplicate.wait()!
		assert answer == also
		assert answer.contains(if succeeded { 'passed' } else { 'aborted' })
		assert !answer.contains('state')
		assert job_wait(run)! == answer
	}
	assert j.reports()!.len == 0
	assert j.metrics()!.revision == 0
}

fn test_job_refuses_invalid_declarations_and_corrupt_storage() ! {
	root := job_tmp()!
	defer { os.rmdir_all(root) or {} }
	def := job_declaration()!
	if _ := open_job('', 'review', def) {
		assert false
	}
	if _ := open_job(root, ' ', def) {
		assert false
	}
	for invalid in [def.replace('"rerun"', '"unsafe"'),
		def.replace('"concurrency":1', '"concurrency":0'),
		def.replace('"persist":true', '"persist":false'),
		def.replace('"additionalProperties":false', '"additionalProperties":true'),
		def.replace('"version":1', '"version":1,"version":2')] {
		assert invalid != def
		if _ := open_job(root, 'review', invalid) {
			assert false
		}
	}
	j := open_job(root, 'corrupt', def)!
	if _ := j.start(job_args, 'bad\nkey') {
		assert false
	}
	if _ := j.start('{"service":"billing","service":"stale"}', none) {
		assert false
	}
	if _ := j.start('{"service":"' + 'a'.repeat(8192) + '"}', none) {
		assert false
	}
	assert j.metrics()!.revision == 0
	run := j.start(job_args, 'review')!
	address := j.owner.address
	j.close()!
	head := chord.read(root, job_scope, address)!
	name := 'chord.jobs/' + run.id
	mut data := head.docs[name]!.as_map()
	data['restarts'] = 5
	chord.commit(root, job_scope, address, head.revision, 'test', j.owner.def.digest, {
		name: json2.Any(data)
	}, [])!
	for _ in 0 .. 2 {
		if _ := open_job(root, 'corrupt', def) {
			assert false
		} else {
			assert err.msg() == job_corrupt
		}
	}
	assert chord.read(root, job_scope, address)!.revision == head.revision + 1
}

fn test_job_failed_publication_preserves_pending_and_promise() ! {
	root := job_tmp()!
	defer { os.rmdir_all(root) or {} }
	def := job_declaration()!
	j := open_job(root, 'review', def)!
	defer { j.close() or {} }
	run := j.start(job_args, 'review')!
	mut owner := j.owner
	owner.revision = 0
	if _ := j.claim() {
		assert false
	}
	assert owner.rows[0].phase == 1 && owner.rows[0].ticket == 0
	owner.revision = 1
	job_take(j, 'running')!.succeed('"passed"')!
	work := job_take(j, 'finishing')!
	owner.revision = 0
	if _ := work.finish() {
		assert false
	}
	if _ := run.outcome(0) {
		assert false
	}
	owner.revision = 3
	work.finish()!
	assert job_wait(run)!.contains('passed')
}

fn test_job_restart_timing() ! {
	root := job_tmp()!
	defer { os.rmdir_all(root) or {} }
	def := job_declaration()!
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{cap: 100}
	for round in 0 .. (if measuring { 110 } else { 1 }) {
		id := 'release-${round}'
		j := open_job(root, id, def)!
		timer := time.new_stopwatch()
		run := j.start(job_args, 'review')!
		work := job_take(j, 'running')!
		work.progress('{"n":1}')!
		work.succeed('"passed"')!
		j.close()!
		reopened := open_job(root, id, def)!
		handle := reopened.find(run.id)!
		job_take(reopened, 'finishing')!.finish()!
		answer := handle.outcome(0)!
		info := reopened.metrics()!
		reopened.close()!
		elapsed := timer.elapsed().nanoseconds()
		assert field(answer.as_map(), 'result').str() == 'passed'
		assert encode(field(answer.as_map(), 'state')) == '{"n":1}'
		assert info.revision == 5 && info.active == 0
		if round >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'commits': json2.Any(5)
		'runs':    1
		'reopens': 1
		'warmup':  10
		'samples': samples.len
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(samples.map(json2.Any(it)))
	}))
}
const chained_declaration = '{"name":"release.check","version":1,"concurrency":1,
	"args":{"type":"object","properties":{"service":{"type":"string"},"crashedIn":{"type":"string"}},"required":["service"],"additionalProperties":false},
	"result":{"type":"string"},"persist":{"resume":"rerun"},
	"state":{"name":"progress","version":1,"persist":true,"initial":{"n":0},
	"schema":{"type":"object","properties":{"n":{"type":"integer"}},"required":["n"],"additionalProperties":false}}}'

fn test_job_interrupt_and_replace_are_one_commit_with_same_key() ! {
	root := job_tmp()!
	defer { os.rmdir_all(root) or {} }
	for keyed in [true, false] {
		name := if keyed { 'keyed' } else { 'unkeyed' }
		mut host := open_job(root, name, chained_declaration)!
		mut key := ?string(none)
		if keyed { key = 'check' }
		original := host.start(job_args, key)!
		for count in 0 .. 5 {
			w := job_take(host, 'running')!
			if count == 0 { w.progress('{"n":7}')! }
			interrupt_job_host(host)
			assert w.aborted()
			if _ := w.succeed('"stale"') { assert false }
			host = open_job(root, name, chained_declaration)!
		}
		if _ := original.outcome(0) { assert false } else { assert err.msg() == job_closed }
		first := job_take(host, 'finishing')!
		assert first.id == original.id
		// Lose the first finish before replacement. The next host must
		// see only the exhausted job and must not rerun its old body.
		interrupt_job_host(host)
		host = open_job(root, name, chained_declaration)!
		defer { host.close() or {} }
		incarnation := rand.uuid_v4()
		if _ := chain_interrupted_job(first, incarnation) { assert false }
		last := job_take(host, 'finishing')!
		saved := host.find(original.id)!
		revision := host.metrics()!.revision
		if _ := chain_interrupted_job(last, '') { assert false }
		assert host.metrics()!.revision == revision
		assert host.metrics()!.active == 1
		next := chain_interrupted_job(last, incarnation)!
		assert next.id != original.id
		assert host.metrics()!.revision == revision + 1
		assert host.metrics()!.active == 1
		assert saved.outcome(0)!.as_map()['kind']!.str() == 'failed'
		if _ := chain_interrupted_job(last, incarnation) { assert false }
		if _ := host.find(original.id) { assert false }
		snapshot := chord.read(root, job_scope, host.owner.address)!
		assert 'chord.jobs/' + original.id !in snapshot.docs
		assert 'chord.job-states/' + original.id !in snapshot.docs
		assert 'chord.jobs/' + next.id in snapshot.docs
		assert 'chord.job-states/' + next.id in snapshot.docs
		// Lose the new process before the next reservation.
		interrupt_job_host(host)
		host = open_job(root, name, chained_declaration)!
		assert host.metrics()!.active == 1
		assert host.owner.rows[0].restarts == 0
		assert host.owner.rows[0].key == key
		if keyed { assert host.start(job_args, key)!.id == next.id }
		run := job_take(host,'running')!
		assert run.id == next.id
		assert run.state.as_map()['n']!.int() == 0
		assert run.args.as_map()['service']!.str() == 'billing'
		assert run.args.as_map()['crashedIn']!.str() == incarnation
		run.succeed('"cleared"')!
		finish := job_take(host,'finishing')!
		if _ := chain_interrupted_job(finish, incarnation) { assert false }
		finish.finish()!
		assert host.metrics()!.active == 0
		host.close()!
	}
}
// Only the crash fixture waits for the preceding owner's SQLite lock.
// Never retry a reservation, a failed restore, or a write. Normal callers
// of open_job must still refuse a second owner immediately.
fn open_after_process_exit(root string, limit int) !JobHost {
	timer := time.new_stopwatch()
	for {
		host := open_job(root, 'crash', chained_declaration) or {
			if err.msg() != 'Worker lock unavailable' || timer.elapsed().milliseconds() >= limit {
				return err
			}
			time.sleep(5 * time.millisecond)
			continue
		}
		return host
	}
	return error(job_invalid)
}

fn test_crash_fixture_never_takes_a_live_job_or_retries_unsafe_roots() ! {
	root := job_tmp()!
	defer { os.rmdir_all(root) or {} }
	host := open_job(root, 'crash', chained_declaration)!
	defer { host.close() or {} }
	run := host.start(job_args, 'review')!
	if _ := open_after_process_exit(root, 20) {
		assert false
	} else {
		assert err.msg() == 'Worker lock unavailable'
	}
	assert host.start(job_args, 'review')!.id == run.id
	host.close()!
	if _ := open_after_process_exit('', 20) {
		assert false
	} else {
		assert err.msg() == job_invalid
	}
	next := open_after_process_exit(root, 20)!
	defer { next.close() or {} }
	assert next.start(job_args, 'review')!.id == run.id
}

// The child has its own lease, heap and SQLite connection. Bypass normal
// close on both sides of the atomic transfer, including the finish claim.
fn testsuite_begin() {
	if os.args.len != 3 || os.args[1] != '--interrupt-job' { return }
	root := os.getwd()
	if !os.file_name(root).starts_with('vroom-job-') { exit(2) }
	host := open_after_process_exit(root, 1500) or {
		match err.msg() {
			'Worker lock unavailable' { exit(11) }
			job_invalid { exit(12) }
			job_corrupt { exit(13) }
			else { exit(3) }
		}
	}
	claims := host.claim() or { exit(4) }
	if claims.len != 1 { exit(5) }
	work := claims[0]
	match os.args[2] {
		'reserve' {
			if work.phase != 'running' { exit(6) }
			work.progress('{"n":7}') or { exit(7) }
		}
		'finish', 'replace' {
			if work.phase != 'finishing' { exit(8) }
			if os.args[2] == 'replace' {
				chain_interrupted_job(work, rand.uuid_v4()) or { exit(9) }
			}
		}
		else { exit(10) }
	}
	exit(42)
}

fn job_process_loss(root string, stage string, attempt int) {
	mut child := os.new_process(os.executable())
	defer { child.close() }
	child.set_work_folder(root)
	child.set_args(['--interrupt-job',stage])
	child.wait()
	reason := match child.code {
		2 { 'working directory' }
		3 { 'open database' }
		4 { 'claim' }
		5 { 'claim count' }
		6, 8 { 'claim phase' }
		7 { 'progress' }
		9 { 'replacement' }
		11 { 'worker lock' }
		12 { 'root or declaration' }
		13 { 'restore' }
		else { 'unexpected process status' }
	}
	assert child.code == 42, 'Job ${stage} attempt ${attempt} failed at ${reason} (exit ${child.code})'
}

fn test_job_chain_after_actual_process_exits() ! {
	root := job_tmp()!
	defer { os.rmdir_all(root) or {} }
	host := open_job(root,'crash',chained_declaration)!
	original := host.start(job_args, 'review')!
	host.close()!
	for i in 1 .. 6 { job_process_loss(root, 'reserve', i) }
	job_process_loss(root, 'finish', 1)
	job_process_loss(root, 'replace', 1)
	next := open_job(root,'crash',chained_declaration)!
	defer { next.close() or {} }
	assert next.running()!.len == 1
	fresh := next.start(job_args,'review')!
	assert fresh.id != original.id
	item := job_take(next,'running')!
	assert item.id == fresh.id && item.state.as_map()['n']!.int() == 0
	assert item.args.as_map()['service']!.str() == 'billing'
	assert item.args.as_map()['crashedIn']!.str().len == 36
	item.succeed('"ok"')!
	job_take(next,'finishing')!.finish()!
	assert next.running()!.len == 0
}
