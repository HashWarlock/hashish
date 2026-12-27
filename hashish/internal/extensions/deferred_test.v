module extensions

import hashish.internal.model { ModelDeferred, field, parse_json, sha }
import io
import json2
import os
import rand
import time

const saved_job = '{"id":"job-17","api":"faux","modelId":"local","data":"[1.125,true,null]","expiresAt":0}'
const pending = '{"protocol":1,"name":"ext.model-wait","deferred":{}}'
const cancelled = '{"protocol":1,"name":"ext.model-wait","cancelled":true}'
const completed = '{"protocol":1,"name":"ext.model-wait","output":{"text":"Ready","model":"local","inputTokens":7,"outputTokens":1}}'
const request_id = '720dd53b-01ad-4b51-9a04-5c674e66f15e'
const other_id = '6561804d-0e9c-469e-89a1-f5579bb7449d'
const generate_input = '{"requestId":"' + request_id + '","prompt":"Hello","context":{"private":true}}'

fn selected_input(id string) string {
	return generate_input[..generate_input.len - 1] + ',"modelId":"' + id + '"}'
}

fn thinking_input() string {
	return selected_input('local').replace('"local"}', '"local","thinkingLevel":"off"}')
}

fn polling_worker() !Manifest {
	return Manifest{
		name:      'ext.model-wait'
		kind:      'tool'
		input:     parse_json('{"requestId":"string","prompt":"string","context":"object"}')!.as_map()
		output:    parse_json('{"text":"string","model":"string","inputTokens":"integer","outputTokens":"integer"}')!.as_map()
		retry:     parse_json('{"enabled":false,"maxRetries":0,"baseDelayMs":2000,"maxAgentDelayMs":60000}')!.as_map()
		max_polls: 2
	}
}

fn expect_deferred(err IError, delay int) {
	if err is ModelDeferred {
		assert err.poll_after_ms == delay
		assert err.msg() == 'Model response deferred'
	} else {
		assert false, err.msg()
	}
}

fn reject_deferred(worker Manifest, frame string, stream ModelStream) {
	if _ := worker.finish_response(frame, stream) {
		assert false, frame
	} else {
		assert err !is ModelDeferred && err.msg() == invalid_response
	}
}

fn test_deferred_frame_has_only_an_optional_bounded_integer_delay() ! {
	worker := polling_worker()!
	for delay in [-1, 0, 1, 600000] {
		frame := if delay < 0 { pending } else { pending.replace('{}', '{"pollAfterMs":' + delay.str() + '}') }
		if _ := worker.finish_response(frame, ModelStream{}) {
			assert false
		} else {
			expect_deferred(err, if delay < 0 { 5000 } else { delay })
		}
	}
	for value in ['true', 'null', '"1"', '1.0', '1e0', '0.25', '-1', '600001', '4294967297',
		'18446744073709551615', '[]', '{}'] {
		reject_deferred(worker, pending.replace('{}', '{"pollAfterMs":' + value + '}'), ModelStream{})
	}
	for bad in [
		pending.replace(':1,', ':1.0,'),
		pending.replace('ext.model-wait', 'ext.model-other'),
		pending.replace('"protocol":1,', ''),
		pending.replace('"name":', '"name":"other","name":'),
		pending.replace('"deferred":', '"deferred":{},"deferred":'),
		pending.replace('"deferred":', '"failure":{"httpStatus":429},"deferred":'),
		completed.replace('"output":', '"deferred":{},"output":'),
		pending.replace('{}', 'null'),
		pending.replace('{}', '[]'),
		pending.replace('{}', '{"handle":"private"}'),
		pending.replace('{}', '{"pollAfterMs":1,"requestId":"private"}'),
		pending.replace('{}', '{"pollAfterMs":1,"pollAfter\\u004ds":2}'),
	] {
		reject_deferred(worker, bad, ModelStream{})
	}
	reject_deferred(worker, pending, ModelStream{count: 1, model: 'local', text: 'Rea'})
	reject_deferred(worker, pending, ModelStream{fragment: '\x1e{'})
}

fn test_polling_without_approval_or_a_host_uuid_fails_before_launch() ! {
	worker := polling_worker()!
	for unapproved in [
		Manifest{...worker, max_polls: 0},
		Manifest{...worker, max_polls: 257},
		Manifest{...worker, retry: map[string]json2.Any{}},
		Manifest{...worker, name: 'ext.wait'},
	] {
		assert !unapproved.can_poll()
		reject_deferred(unapproved, pending.replace(worker.name, unapproved.name), ModelStream{})
		if _ := unapproved.poll(request_id, ignore_preview, ignore_delta) {
			assert false
		} else {
			assert err.msg() == 'Invalid deferred model poll'
		}
	}
	for bad in ['', 'provider-handle', request_id.to_upper(), request_id + '/'] {
		if _ := worker.poll(bad, ignore_preview, ignore_delta) {
			assert false
		} else {
			assert err.msg() == 'Invalid deferred model poll'
		}
		if _ := worker.generate({'requestId': json2.Any(bad)}, ignore_preview, ignore_delta) {
			assert false
		} else {
			assert err.msg() == 'Invalid deferred model request'
		}
	}
}

fn test_cancel_needs_its_own_approval_and_a_host_uuid() ! {
	base := polling_worker()!
	worker := Manifest{...base, cancel_deferred: true}
	for unapproved in [
		base,
		Manifest{...worker, max_polls: 0},
		Manifest{...worker, max_polls: 257},
		Manifest{...worker, retry: map[string]json2.Any{}},
		Manifest{...worker, name: 'ext.wait'},
		Manifest{...worker, kind: 'connector'},
	] {
		if _ := unapproved.cancel(request_id) {
			assert false
		} else {
			assert err.msg() == 'Invalid deferred model cancellation'
		}
	}
	for bad in ['', 'provider-handle', request_id.to_upper(), request_id + '/', request_id + '\n'] {
		if _ := worker.cancel(bad) {
			assert false
		} else {
			assert err.msg() == 'Invalid deferred model cancellation'
		}
	}
}

fn test_cancellation_receipts_are_closed_and_distinct_from_model_replies() ! {
	base := polling_worker()!
	worker := Manifest{...base, cancel_deferred: true}
	worker.cancellation_receipt(cancelled)!
	worker.cancellation_receipt(' { "name":"ext.model-wait", "cancelled": true, "protocol": 1 }\n')!
	reject_deferred(worker, cancelled, ModelStream{})
	for bad in [
		'', 'true', '[]', '{}', pending, completed,
		cancelled.replace('true', 'false'),
		cancelled.replace('true', 'null'),
		cancelled.replace('true', '"true"'),
		cancelled.replace('true', '1'),
		cancelled.replace('true', '{}'),
		cancelled.replace('true', '[]'),
		cancelled.replace('true', 'true,"handle":"private"'),
		cancelled.replace('true', 'true,"failure":{"httpStatus":429}'),
		cancelled.replace('true', 'true,"cancelled":true'),
		cancelled.replace('"cancelled":', '"cancell\\u0065d":false,"cancelled":'),
		cancelled.replace('"name":', '"name":"other","name":'),
		cancelled.replace('"protocol":', '"protocol":0,"protocol":'),
		cancelled.replace(':1,', ':1.0,'),
		cancelled.replace(':1,', ':1e0,'),
		cancelled.replace(':1,', ':"1",'),
		cancelled.replace(':1,', ':2,'),
		cancelled.replace('ext.model-wait', 'ext.model-other'),
		cancelled.replace('cancelled', 'deferred'),
		cancelled + '\n' + cancelled,
		cancelled + '\x00',
		cancelled + '\xff',
	] {
		if _ := worker.cancellation_receipt(bad) {
			assert false, bad
		} else {
			assert err.msg() == invalid_response
		}
	}
}

// A pinned copy of the native test executable checks the entire frame.
// Polls must never repeat the prompt or context, even as extra fields.
fn testsuite_begin() {
	if os.file_name(os.executable()) !in ['ext.model-wait', 'ext.model-wait.exe'] { return }
	raw := io.read_all(reader: os.stdin()) or { exit(2) }
	prefix := '{"protocol":1,"kind":"tool","name":"ext.model-wait",'
	frame := raw.bytestr()
	if frame == prefix + '"input":' + generate_input + '}\n' {
		print(pending.replace('{}', '{"pollAfterMs":0}'))
	} else if frame == prefix + '"input":' + thinking_input() + '}\n'
		|| frame == prefix + '"input":' + selected_input('local').replace('Hello', 'Deferred') + '}\n' {
		print(pending)
	} else if frame == prefix + '"input":' + selected_input('local') + '}\n'
		|| frame == prefix + '"input":' + selected_input('other') + '}\n' {
		print(completed)
	} else if frame == prefix + '"poll":{"requestId":"' + request_id + '","handle":' + saved_job + '}}\n'
		|| frame == prefix + '"cancel":{"requestId":"' + request_id + '","handle":' + saved_job + '}}\n' {
		$if linux {
			info := os.stat('/dev/stdin') or { exit(4) }
			if info.get_filetype() != .fifo { exit(5) }
		}
		if os.getenv('HASHISH_EXTENSIONS_DIR') != '' || os.args.len != 1
			|| os.real_path(os.getwd()) != os.real_path(os.dir(os.executable())) { exit(6) }
		print(if frame.contains('"poll":') { completed } else { cancelled })
	} else if frame == prefix + '"poll":{"requestId":"' + request_id + '"}}\n' {
		print('\x1e{"protocol":1,"name":"ext.model-wait","model":"local","delta":"Rea"}\n')
		print(completed)
	} else if frame == prefix + '"poll":{"requestId":"' + other_id + '"}}\n' {
		print(pending)
	} else if frame == prefix + '"cancel":{"requestId":"' + request_id + '"}}\n' {
		print(cancelled)
	} else if frame == prefix + '"cancel":{"requestId":"' + other_id + '"}}\n' {
		print('\x1e{"protocol":1,"name":"ext.model-wait","model":"local","delta":"Rea"}\n')
		print(cancelled)
	} else {
		exit(3)
	}
	exit(0)
}

fn test_only_approved_generation_and_poll_receive_a_deferred_signal() ! {
	dir := os.join_path(os.real_path(os.temp_dir()), 'hashish poll-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	env := os.environ()
	key := 'HASHISH_EXTENSIONS_DIR'
	defer {
		if key in env { os.setenv(key, env[key], true) } else { os.unsetenv(key) }
		os.rmdir_all(dir) or {}
	}
	file := $if windows { 'ext.model-wait.exe' } $else { 'ext.model-wait' }
	path := os.join_path(dir, file)
	os.cp(os.executable(), path)!
	$if !windows {
		os.chmod(path, 0o700)!
	}
	os.setenv(key, dir, true)
	base := polling_worker()!
	worker := Manifest{...base, digest: sha(os.read_file(path)!)}
	input := parse_json(generate_input)!.as_map()
	if _ := worker.invoke(input) {
		assert false
	} else {
		assert err.msg() == 'Deferred model requires a Vroom generation'
	}
	seen := chan int{cap: 3}
	first := fn [seen] () { seen <- 1 }
	if _ := worker.generate(input, ignore_preview, first) {
		assert false
	} else {
		expect_deferred(err, 0)
	}
	if _ := worker.poll(other_id, ignore_preview, first) {
		assert false
	} else {
		expect_deferred(err, 5000)
	}
	assert seen.len == 0
	answer := worker.poll(request_id, ignore_preview, first)!
	assert seen.len == 1 && answer == field(parse_json(completed)!.as_map(), 'output')
	check_model_selection(worker, answer)!
	cancellable := Manifest{...worker, cancel_deferred: true}
	cancellable.cancel(request_id)!
	if _ := cancellable.cancel(other_id) {
		assert false
	} else {
		assert err.msg() == invalid_response
	}
	wrong_image := Manifest{...cancellable, digest: sha('other')}
	if _ := wrong_image.cancel(request_id) {
		assert false
	} else {
		assert err.msg() == install_error
	}
	stale := Manifest{...worker, digest: sha('other')}
	if _ := stale.poll(request_id, ignore_preview, first) {
		assert false
	} else {
		assert err.msg() == install_error
	}
}

// The selected ID and effective level travel once on start. The exact same
// legacy poll and cancellation frames must still work for either opt-in.
fn check_model_selection(base Manifest, answer json2.Any) ! {
	mut fields := base.input.clone()
	fields['modelId'] = 'string'
	worker := Manifest{
		...base
		input: fields
		model_ids: ['local', 'other']
		cancel_deferred: true
	}
	direct := Manifest{...worker, max_polls: 0, cancel_deferred: false}
	selected := parse_json(selected_input('local'))!.as_map()
	secured := Manifest{...worker, deferred_api: 'faux'}
	assert secured.poll_job(request_id, 'local', saved_job, ignore_preview, ignore_delta)! == answer
	secured.cancel_job(request_id, 'local', saved_job)!
	if os.getenv('HASHISH_JOB_PIPE_BENCH') == '1' { measure_job_poll(secured, answer)! }
	if _ := secured.poll_model(request_id, 'local', ignore_preview, ignore_delta) { assert false }
	if _ := secured.poll_job(request_id, 'other', saved_job, ignore_preview, ignore_delta) { assert false }
	if _ := worker.poll_job(request_id, 'local', saved_job, ignore_preview, ignore_delta) { assert false }
	if _ := secured.cancel(request_id) { assert false }
	assert direct.invoke(selected)! == answer
	assert worker.generate(selected, ignore_preview, ignore_delta)! == answer
	wrong := parse_json(selected_input('other'))!.as_map()
	if _ := direct.invoke(wrong) { assert false } else { assert err.msg() == invalid_response }
	if _ := worker.generate(wrong, ignore_preview, ignore_delta) {
		assert false
	} else {
		assert err.msg() == invalid_response
	}
	start := parse_json(selected_input('local').replace('Hello', 'Deferred'))!.as_map()
	if _ := worker.generate(start, ignore_preview, ignore_delta) {
		assert false
	} else {
		expect_deferred(err, 5000)
	}
	if _ := worker.poll(request_id, ignore_preview, ignore_delta) {
		assert false
	} else {
		assert err.msg() == 'Invalid deferred model poll'
	}
	if _ := base.poll_model(request_id, 'local', ignore_preview, ignore_delta) {
		assert false
	} else {
		assert err.msg() == 'Invalid deferred model poll'
	}
	for invalid in ['', 'Local', 'removed'] {
		if _ := worker.poll_model(request_id, invalid, ignore_preview, ignore_delta) {
			assert false
		} else {
			assert err.msg() == 'Invalid deferred model poll'
		}
	}
	seen := chan int{cap: 4}
	first := fn [seen] () { seen <- 1 }
	if _ := worker.poll_model(other_id, 'local', ignore_preview, first) {
		assert false
	} else {
		expect_deferred(err, 5000)
	}
	if _ := worker.poll_model(request_id, 'other', ignore_preview, first) {
		assert false
	} else {
		assert err is PreviewDenied
	}
	assert seen.len == 0
	assert worker.poll_model(request_id, 'local', ignore_preview, first)! == answer
	assert seen.len == 1
	worker.cancel(request_id)!

	mut expanded := fields.clone()
	expanded['thinkingLevel'] = 'string'
	thinking := Manifest{
		...worker
		input: expanded
		thinking_levels: {'local': ['off'], 'other': ['off', 'high']}
	}
	if _ := thinking.generate(parse_json(thinking_input())!.as_map(), ignore_preview, first) {
		assert false
	} else {
		expect_deferred(err, 5000)
	}
	assert thinking.poll_model(request_id, 'local', ignore_preview, first)! == answer
	assert seen.len == 2
	thinking.cancel(request_id)!
}

fn test_job_frames_require_matching_api_model_and_explicit_enrollment() ! {
	base := polling_worker()!
	mut fields := base.input.clone()
	fields['modelId'] = 'string'
	worker := Manifest{...base, input: fields, model_ids: ['local', 'other'], deferred_api: 'faux'}
	stream := ModelStream{expected_model: 'local'}
	frame := pending.replace('{}', '{"handle":' + saved_job + ',"pollAfterMs":0}')
	if _ := worker.finish_response(frame, stream) {
		assert false
	} else {
		if err is ModelDeferred {
			assert err.private_job == saved_job
			assert err.poll_after_ms == 0
			assert !err.msg().contains('job-17')
		} else { assert false, err.msg() }
	}
	reject_deferred(base, frame, ModelStream{})
	reject_deferred(worker, pending, stream)
	reject_deferred(worker, frame, ModelStream{expected_model: 'other'})
	reject_deferred(worker, frame, ModelStream{expected_model: 'local', count: 1})
	for invalid in [
		saved_job.replace('faux', 'other'),
		saved_job.replace('local', 'other'),
		saved_job.replace('job-17', ''),
		saved_job.replace('"id":', '"i\\u0064":"other","id":'),
		saved_job.replace('"id":', '"url":"x","id":'),
		saved_job.replace('"id":', '"extra":'),
		saved_job.replace('"id":"job-17"', '"id":true'),
		saved_job.replace('[1.125,true,null]', '{'),
		saved_job.replace('[1.125,true,null]', '1'.repeat(2049)),
		saved_job.replace(':0}', ':0.0}'),
		saved_job.replace(':0}', ':1}'),
		saved_job.replace(':0}', ':-1}'),
		saved_job.replace(':0}', ':9007199254740992}'),
	] {
		reject_deferred(worker, frame.replace(saved_job, invalid), stream)
		if _ := worker.check_job(invalid, 'local') { assert false }
	}
}

// Time one verified worker launch, private poll and decoded response.
// Exclude the keystore, network, scheduling and SQLite from this measurement.
fn measure_job_poll(worker Manifest, answer json2.Any) ! {
	mut ns := []i64{cap: 100}
	for i in 0 .. 110 {
		sw := time.new_stopwatch()
		got := worker.poll_job(request_id, 'local', saved_job, ignore_preview, ignore_delta)!
		elapsed := sw.elapsed().nanoseconds()
		assert got == answer
		if i >= 10 { ns << elapsed }
	}
	mut sorted := ns.clone()
	sorted.sort()
	println(json2.encode({
		'warmup':  json2.Any(10)
		'samples': ns.len
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      ns.map(json2.Any(it))
	}))
}
