module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { AttemptUsage, ModelFailure, encode, field, parse_json, sha, str_field, valid_read_consent }
import json2
import os
import rand
import time

const draft_user = sha('draft reviewer')
const draft_author = 'reviewer@' + draft_user
const draft_pin = sha('draft policy')

fn draft_allow() ! {}

fn draft_edit(root string, id string, revision int) ! {
	mut args := {
		'id':        json2.Any(id)
		'revision':  revision
		'requestId': rand.uuid_v4()
	}
	if revision == 0 {
		args['action'] = 'create'
		args['title'] = 'Private planning'
	} else {
		args['action'] = 'message'
		args['message'] = 'Dispatch message ' + revision.str()
	}
	apply(root, 'shop', draft_author, args)!
}

fn draft_setup(root string) !map[string]json2.Any {
	id := rand.uuid_v4()
	for i in 0 .. 5 { draft_edit(root, id, i)! }
	plan := summary_plan(root, 'shop', id, 5, 1)!.as_map()
	assert number(field(plan, 'through'))! == 3
	assert can_draft_plan(plan)
	return {
		'id':               json2.Any(id)
		'action':           'draft_summary'
		'revision':         5
		'requestId':        rand.uuid_v4()
		'keepRecentTokens': 1
		'hash':             field(plan, 'hash')
		'provider':         'local_reply'
		'modelId':          'fixture'
		'thinkingLevel':    'low'
		'focus':            'Capacity'
	}
}

fn draft_reply() map[string]json2.Any {
	return {
		'text':         json2.Any(' Private model proposal. ')
		'model':        'fixture'
		'inputTokens':  16
		'outputTokens': 4
		'stopReason':   'stop'
	}
}

fn draft_worker(input map[string]json2.Any) !json2.Any {
	assert input.len == 5
	assert str_field(input, 'modelId') == 'fixture'
	assert str_field(input, 'thinkingLevel') == 'low'
	assert str_field(input, 'prompt').ends_with('Additional focus: Capacity')
	context := field(input, 'context').as_map()
	assert context.len == 4
	assert str_field(context, 'purpose') == 'summary'
	assert str_field(context, 'trust') == 'untrusted'
	assert str_field(context, 'system') == summary_system_prompt
	assert str_field(context, 'transcript') == '[User]: Dispatch message 1\n\n[User]: Dispatch message 2\n\n[User]: Dispatch message 3'
	return draft_reply()
}

fn unexpected_draft(_ map[string]json2.Any) !json2.Any {
	assert false
	return error('Unexpected dispatch')
}

fn draft_count(root string) !int {
	return number(field(usage(root, 'shop', draft_user)!.as_map(), 'responses'))!
}

fn test_draft_uses_only_selected_data_and_publishes_separately() ! {
	root := os.join_path(os.temp_dir(), 'draft-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := draft_setup(root)!
	id := str_field(args, 'id')
	before := encode(read(root, 'shop', id)!)
	answer := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, draft_worker)!
	assert answer.as_map().len == 9
	assert str_field(answer.as_map(), 'text') == 'Private model proposal.'
	assert draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, unexpected_draft)! == answer
	assert encode(read(root, 'shop', id)!) == before
	assert list(root, 'shop')!.len == 1
	assert watch(root, 'shop', id, 5, 100)!.len == 0
	assert draft_count(root)! == 1
	other := 'reviewer@' + sha('second reviewer')
	second := draft_summary(root, 'shop', other, draft_pin, args, draft_allow, fn (_ map[string]json2.Any) !json2.Any {
		mut reply := draft_reply()
		reply['text'] = 'Other private draft'
		return reply
	})!
	assert second != answer
	assert draft_count(root)! == 1
	for key, value in {
		'focus':         'New'
		'provider':      'second'
		'modelId':       'new'
		'thinkingLevel': 'off'
		'toolMode':      'read'
		'hash':          sha('other')
		'focusExtra':    'a'
	} {
		mut changed := args.clone()
		changed[key] = value
		if _ := draft_summary(root, 'shop', draft_author, draft_pin, changed, draft_allow, unexpected_draft) {
			assert false
		}
	}
	if _ := draft_summary(root, 'shop', draft_author, sha('new'), args, draft_allow, unexpected_draft) {
		assert false
	}
	if _ := draft_summary(root, 'shop', draft_author, draft_pin, args, fn () ! {
		return error('revoked')
	}, unexpected_draft) {
		assert false
	}
	publish := {
		'id':               json2.Any(id)
		'action':           'compact'
		'requestId':        rand.uuid_v4()
		'revision':         5
		'keepRecentTokens': 1
		'hash':             field(args, 'hash')
		'message':          'Edited by reviewer'
	}
	compact(root, 'shop', draft_author, publish, draft_allow)!
	after := encode(read_context(root, 'shop', id, 32768)!)
	assert after.contains('Edited by reviewer') && !after.contains('Private model proposal')
	if _ := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, unexpected_draft) {
		assert false
	}
}

fn test_draft_crash_reuses_worker_id_and_rejects_late_or_duplicate_writes() ! {
	root := os.join_path(os.temp_dir(), 'draft-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := draft_setup(root)!
	d := prepare_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, SummaryRetry{})!
	now := time.now().unix_milli()
	first := d.reserve(now - contracts.durable_lease(true))!
	if _ := d.reserve(first.until - 1) {
		assert false
	}
	second := d.reserve(first.until)!
	assert first.lease != second.lease
	assert field(first.record, 'workerId') == field(second.record, 'workerId')
	assert field(first.record, 'workerId') != field(args, 'requestId')
	if _ := d.settle(first, draft_reply()) {
		assert false
	}
	if _ := d.reserve(now) {
		assert false
	}
	assert draft_count(root)! == 0
	answer := d.settle(second, draft_reply())!
	if _ := d.settle(second, draft_reply()) {
		assert false
	}
	assert draft_count(root)! == 1
	assert d.reserve(now)!.cached == answer
	snapshot := chord.select_docs(root, 'shop', d.object, [d.key])!
	mut corrupt := field(snapshot.docs, d.key).as_map().clone()
	corrupt['text'] = 'Mismatched content'
	chord.commit(root, 'shop', d.object, snapshot.revision, rand.uuid_v4(), d.fingerprint, {
		d.key: json2.Any(corrupt)
	}, [])!
	if _ := d.reserve(now) {
		assert false
	}
	mut changed := args.clone()
	changed['requestId'] = rand.uuid_v4()
	next := prepare_summary(root, 'shop', draft_author, draft_pin, changed, draft_allow, SummaryRetry{})!
	for i in 0 .. 3 { next.reserve(now + i * contracts.durable_lease(true))! }
	if _ := next.reserve(now + 3 * contracts.durable_lease(true)) {
		assert false
	}
}

fn test_summary_draft_fails_closed_during_model_and_rolls_back_meter() ! {
	root := os.join_path(os.temp_dir(), 'draft-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut args := draft_setup(root)!
	id := str_field(args, 'id')
	for value in [' ', 'x'.repeat(1025), '<think>hidden', 'token=ghp_' + 'a'.repeat(36)] {
		args['requestId'] = rand.uuid_v4()
		if _ := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, fn [value] (_ map[string]json2.Any) !json2.Any {
			mut reply := draft_reply()
			reply['text'] = value
			return reply
		}) {
			assert false
		}
		if _ := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, unexpected_draft) {
			assert false
		}
	}
	for key, value in {
		'model':        json2.Any('other')
		'stopReason':   'length'
		'outputTokens': -1
		'inputTokens':  10000001
		'tool':         'search'
	} {
		args['requestId'] = rand.uuid_v4()
		if _ := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, fn [key, value] (_ map[string]json2.Any) !json2.Any {
			mut reply := draft_reply()
			reply[key] = value
			return reply
		}) {
			assert false
		}
	}
	args['requestId'] = rand.uuid_v4()
	if _ := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, fn (_ map[string]json2.Any) !json2.Any {
		return error('Secret diagnostics')
	}) {
		assert false
	} else {
		assert !err.msg().contains('Secret')
	}
	args['requestId'] = rand.uuid_v4()
	flag := os.join_path(root, 'revoked')
	guard := fn [flag] () ! {
		if os.exists(flag) { return error('Access changed') }
	}
	if _ := draft_summary(root, 'shop', draft_author, draft_pin, args, guard, fn [flag] (_ map[string]json2.Any) !json2.Any {
		os.write_file(flag, 'revoked')!
		return draft_reply()
	}) {
		assert false
	}
	assert os.exists(flag)
	args['requestId'] = rand.uuid_v4()
	if _ := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, fn [root, id] (_ map[string]json2.Any) !json2.Any {
		draft_edit(root, id, 5)!
		return draft_reply()
	}) {
		assert false
	}
	assert draft_count(root)! == 0
	assert watch(root, 'shop', id, 5, 10)!.len == 1
}

fn test_summary_draft_rejects_ambiguous_consent_and_missing_grants() ! {
	for text in ['{"action":"draft_summary","focus":"x","focus":"y"}',
		'{"action":"draft_summary","revision":1.00000000000000001}'] {
		args := parse_json(text)!
		assert !valid_read_consent(text, args, args.as_map())
	}
	for i in 0 .. 32 {
		assert contracts.summary_draft_access(i & 1 > 0, i & 2 > 0, i & 4 > 0, i & 8 > 0, i & 16 > 0) == (i == 31)
		assert contracts.summary_draft_settle(i & 1 > 0, i & 2 > 0, i & 4 > 0, i & 8 > 0) == (i % 16 == 15)
	}
}

fn draft_times(ns []i64) map[string]json2.Any {
	mut sorted := ns.clone()
	sorted.sort()
	return {
		'ns':    json2.Any(ns.map(json2.Any(it)))
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
	}
}

fn test_private_summary_draft_and_replay_timing() ! {
	if os.getenv('HASHISH_SUMMARY_DRAFT_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'draft-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut args := draft_setup(root)!
	warmup, samples := 10, 100
	mut ns := []i64{cap: samples}
	mut replay := []i64{cap: samples}
	mut backoff := []i64{cap: samples}
	mut wake := []i64{cap: samples}
	for i in 0 .. warmup + samples {
		args['requestId'] = rand.uuid_v4()
		timer := time.new_stopwatch()
		answer := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, draft_worker)!
		elapsed := timer.elapsed().nanoseconds()
		retry := time.new_stopwatch()
		cached := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, unexpected_draft)!
		replayed := retry.elapsed().nanoseconds()
		assert cached == answer && elapsed > 0 && replayed > 0
		retry_args := retry_request(args)
		d := prepare_summary(root, 'shop', draft_author, draft_pin, retry_args, draft_allow, draft_settings())!
		now := time.now().unix_milli()
		work := d.reserve(now)!
		store := time.new_stopwatch()
		sleeping := d.schedule_retry(work, ModelFailure{ http_status: 429 }, now, false)!
		saved := store.elapsed().nanoseconds()
		due := field(field(sleeping.as_map(), 'retry').as_map(), 'at').i64()
		assert due == now + 2000
		start := time.new_stopwatch()
		resumed := d.reserve(due)!
		woke := start.elapsed().nanoseconds()
		assert field(work.record, 'workerId') == field(resumed.record, 'workerId')
		assert number(field(resumed.record, 'attempts'))! == 2
		d.settle(resumed, {})!
		if i >= warmup {
			ns << elapsed
			replay << replayed
			backoff << saved
			wake << woke
		}
	}
	assert draft_count(root)! == warmup + samples
	mut batch := draft_times(ns)
	batch['messages'] = 4
	batch['covered'] = 3
	batch['warmup'] = warmup
	batch['samples'] = samples
	batch['replay'] = draft_times(replay)
	batch['backoff'] = draft_times(backoff)
	batch['wake'] = draft_times(wake)
	println(json2.encode(batch))
}

fn draft_settings() SummaryRetry {
	return SummaryRetry{
		approved: {
			'enabled':         json2.Any(true)
			'maxRetries':      3
			'baseDelayMs':     2000
			'maxAgentDelayMs': 5000
		}
	}
}

fn retry_request(original map[string]json2.Any) map[string]json2.Any {
	mut args := original.clone()
	args['requestId'] = rand.uuid_v4()
	args['allowDraftRetry'] = true
	return args
}

fn draft_cancel_args(args map[string]json2.Any) map[string]json2.Any {
	mut cancel := args.clone()
	cancel['action'] = 'cancel_summary'
	return cancel
}

fn draft_control(root string, args map[string]json2.Any) !json2.Any {
	return draft_summary_with_policy(root, 'shop', draft_author, draft_pin, args,
		draft_allow, unexpected_draft, draft_settings())!
}

fn test_summary_retry_reopens_each_sleep_before_at_and_after_the_cap() ! {
	root := os.join_path(os.temp_dir(), 'draft-retry-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := retry_request(draft_setup(root)!)
	mut now := time.now().unix_milli()
	mut key := ''
	for i, delay in [2000, 4000, 5000, 0] {
		d := prepare_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, draft_settings())!
		work := d.reserve(now)!
		if i == 0 { key = str_field(work.record, 'workerId') }
		assert key == str_field(work.record, 'workerId')
		assert number(field(work.record, 'attempts'))! == i + 1
		if _ := d.reserve(now) {
			assert false
		}
		failure := ModelFailure{ http_status: 503 }
		if delay == 0 {
			if _ := d.schedule_retry(work, failure, now, false) {
				assert false
			}
			d.settle(work, {})!
			break
		}
		result := d.schedule_retry(work, failure, now, false)!
		assert field(result.as_map(), 'attempt').int() == i + 1
		now += delay
		assert encode(d.reserve(now - 1)!.cached) == encode(result)
		if _ := d.settle(work, draft_reply()) {
			assert false
		}
		assert draft_count(root)! == 0
	}
	if _ := draft_control(root, args) {
		assert false
	}
	if _ := draft_control(root, draft_cancel_args(args)) {
		assert false
	}
	assert draft_count(root)! == 0
	assert watch(root, 'shop', str_field(args, 'id'), 5, 10)!.len == 0
}

fn test_summary_retry_crash_consumes_attempt_without_double_dispatch_or_double_meter() ! {
	root := os.join_path(os.temp_dir(), 'draft-retry-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := retry_request(draft_setup(root)!)
	d := prepare_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, draft_settings())!
	now := time.now().unix_milli()
	first := d.reserve(now - contracts.durable_lease(true))!
	if _ := d.reserve(now - 1) {
		assert false
	}
	sleeping := d.reserve(now)!.cached
	assert str_field(field(sleeping.as_map(), 'retry').as_map(), 'reason') == 'interrupted'
	assert encode(d.reserve(now + 1999)!.cached) == encode(sleeping)
	mut different := draft_settings().approved.clone()
	different['maxRetries'] = 8
	if _ := draft_summary_with_policy(root, 'shop', draft_author, draft_pin, args, draft_allow,
		unexpected_draft, SummaryRetry{ approved: different }) {
		assert false
	}
	mut without := args.clone()
	without.delete('allowDraftRetry')
	if _ := draft_control(root, without) {
		assert false
	}
	if _ := draft_summary_with_policy(root, 'shop', draft_author, draft_pin, args,
		fn () ! { return error('revoked') }, unexpected_draft, draft_settings()) {
		assert false
	}
	next := d.reserve(now + 2000)!
	assert field(first.record, 'workerId') == field(next.record, 'workerId')
	assert first.lease != next.lease
	if _ := d.settle(first, draft_reply()) {
		assert false
	}
	reply := d.settle(next, draft_reply())!
	assert draft_control(root, args)! == reply
	if _ := draft_control(root, draft_cancel_args(args)) {
		assert false
	}
	assert draft_count(root)! == 1
}

fn test_summary_retry_cancellation_fences_late_results_and_preserves_another_lease() ! {
	root := os.join_path(os.temp_dir(), 'draft-retry-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := retry_request(draft_setup(root)!)
	d := prepare_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, draft_settings())!
	now := time.now().unix_milli()
	first := d.reserve(now)!
	d.schedule_retry(first, ModelFailure{ http_status: 502 }, now, false)!
	other := retry_request(args)
	second := prepare_summary(root, 'shop', draft_author, draft_pin, other, draft_allow, draft_settings())!
	running := second.reserve(now)!
	canceled := draft_control(root, draft_cancel_args(args))!
	assert str_field(canceled.as_map(), 'status') == 'cancelled'
	assert draft_control(root, draft_cancel_args(args))! == canceled
	if _ := d.reserve(now + 60000) {
		assert false
	}
	assert second.owns(running, chord.select_docs(root, 'shop', second.object, [
		second.key,
		'active',
	])!)
	draft_control(root, draft_cancel_args(other))!
	if _ := second.settle(running, draft_reply()) {
		assert false
	}
	if _ := second.schedule_retry(running, ModelFailure{ http_status: 503 }, now, false) {
		assert false
	}
	if _ := draft_control(root, other) {
		assert false
	}
	assert draft_count(root)! == 0
}

fn test_summary_retry_refuses_tampered_sleep_and_stale_context() ! {
	root := os.join_path(os.temp_dir(), 'draft-retry-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := retry_request(draft_setup(root)!)
	d := prepare_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, draft_settings())!
	now := time.now().unix_milli()
	work := d.reserve(now)!
	d.schedule_retry(work, ModelFailure{ http_status: 429 }, now, false)!
	snapshot := chord.select_docs(root, 'shop', d.object, [d.key])!
	mut row := field(snapshot.docs, d.key).as_map().clone()
	row['retry'] = {
		'from':   json2.Any(now)
		'at':     now + 1
		'reason': 'transient'
	}
	chord.commit(root, 'shop', d.object, snapshot.revision, rand.uuid_v4(), d.fingerprint,
		{
			d.key: json2.Any(row)
		}, [])!
	if _ := d.reserve(now + 1) {
		assert false
	}
	// Even an internally consistent record cannot shorten the approved delay.
	seal_draft(mut row)
	chord.commit(root, 'shop', d.object, snapshot.revision + 1, rand.uuid_v4(), d.fingerprint,
		{
			d.key: json2.Any(row)
		}, [])!
	if _ := d.reserve(now + 1) {
		assert false
	}
	fresh := retry_request(args)
	other := prepare_summary(root, 'shop', draft_author, draft_pin, fresh, draft_allow, draft_settings())!
	second := other.reserve(now)!
	draft_edit(root, str_field(fresh, 'id'), 5)!
	if _ := other.schedule_retry(second, ModelFailure{ http_status: 503 }, now, false) {
		assert false
	}
	if _ := draft_control(root, fresh) {
		assert false
	}
	assert draft_count(root)! == 0
}

fn test_summary_retry_only_typed_transient_failures_can_sleep() ! {
	root := os.join_path(os.temp_dir(), 'draft-retry-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := draft_setup(root)!
	for failure in [ModelFailure{ http_status: 400 },
		ModelFailure{ http_status: 429, provider_limit: true },
		ModelFailure{ interrupted: true, http_status: 500 }, ModelFailure{}] {
		req := retry_request(args)
		if _ := draft_summary_with_policy(root, 'shop', draft_author, draft_pin, req, draft_allow,
			fn [failure] (_ map[string]json2.Any) !json2.Any { return failure }, draft_settings()) {
			assert false
		}
		if _ := draft_control(root, req) {
			assert false
		}
	}
	req := retry_request(args)
	if _ := draft_summary_with_policy(root, 'shop', draft_author, draft_pin, req, draft_allow,
		fn (_ map[string]json2.Any) !json2.Any { return error('HTTP 503 retry now') }, draft_settings()) {
		assert false
	}
	if _ := draft_control(root, req) {
		assert false
	}
	assert draft_count(root)! == 0
}

fn test_draft_provider_wait_reopens_without_reusing_a_superseded_lease() ! {
	root := os.join_path(os.temp_dir(), 'draft-provider-wait-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	req := retry_request(draft_setup(root)!)
	now := time.now().unix_milli()
	d := prepare_summary(root, 'shop', draft_author, draft_pin, req, draft_allow, draft_settings())!
	work := d.reserve(now)!
	wait := d.schedule_retry(work, ModelFailure{http_status:429, retry_after_ms:4700}, now, false)!
	retry := field(wait.as_map(), 'retry').as_map()
	assert field(retry, 'at').i64() == now + 4700 && field(retry, 'retryAfterMs').int() == 4700
	other := prepare_summary(root, 'shop', draft_author, draft_pin, req, draft_allow, draft_settings())!
	assert encode(other.reserve(now + 4699)!.cached) == encode(wait)
	resumed := other.reserve(now + 4700)!
	assert str_field(resumed.record, 'workerId') == str_field(work.record, 'workerId')
	assert number(field(resumed.record, 'attempts'))! == 2
	if _ := d.settle(work, draft_reply()) { assert false }
	if _ := other.schedule_retry(resumed, ModelFailure{http_status:503, retry_after_ms:5001}, now + 4700, false) {
		assert false
	}
	other.settle(resumed, {})!
}

fn test_draft_failed_usage_is_fenced_private_and_distinct_from_replies() ! {
	root := os.join_path(os.temp_dir(), 'draft-usage-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := draft_setup(root)!
	id := str_field(args, 'id')
	before := encode(read(root, 'shop', id)!)
	failure := ModelFailure{http_status: 429, usage: AttemptUsage{'fixture', 7, 1}}
	request := retry_request(args)
	d := prepare_summary(root, 'shop', draft_author, draft_pin, request, draft_allow, draft_settings())!
	now := time.now().unix_milli()
	work := d.reserve(now)!
	wrong := ModelFailure{http_status: 429, usage: AttemptUsage{'other', 1, 2}}
	if _ := d.schedule_retry(work, wrong, now, false) { assert false }
	if _ := d.schedule_retry(work, failure, work.until, false) { assert false }
	if _ := d.schedule_retry(work, failure, work.until, true) { assert false }
	denied := SummaryDraft{...d, guard: fn () ! { return error('Revoked') }}
	if _ := denied.schedule_retry(work, failure, now, false) { assert false }
	assert 'failedUsage' !in usage_report(root, 'shop', draft_user)!
	waiting := d.schedule_retry(work, failure, now, false)!
	assert str_field(waiting.as_map(), 'status') == 'retry'
	assert !encode(waiting).contains('inputTokens')
	if _ := d.schedule_retry(work, failure, now, false) { assert false }
	assert draft_count(root)! == 0
	assert field(field(usage_report(root, 'shop', draft_user)!, 'failedUsage').as_map(), 'attempts').int() == 1
	reopened := prepare_summary(root, 'shop', draft_author, draft_pin, request, draft_allow, draft_settings())!
	next := reopened.reserve(now + 2000)!
	if _ := d.schedule_retry(work, failure, now, false) { assert false }
	reply := reopened.settle(next, draft_reply())!
	assert reopened.run(unexpected_draft)! == reply
	assert draft_count(root)! == 1
	// No retry consent. A terminal HTTP failure still has a valid receipt.
	if _ := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow,
		fn (_ map[string]json2.Any) !json2.Any {
			return ModelFailure{http_status: 400, usage: AttemptUsage{'fixture', 9, 0}}
		}) {
		assert false
	} else {
		assert err.msg() == 'Summary inference failed'
	}
	report := usage_report(root, 'shop', draft_user)!
	failed := field(report, 'failedUsage').as_map()
	total := field(report, 'reportedUsage').as_map()
	assert field(failed, 'attempts').int() == 2
	assert field(failed, 'inputTokens').int() == 16 && field(failed, 'outputTokens').int() == 1
	assert field(total, 'attempts').int() == 3
	assert field(total, 'inputTokens').int() == 32 && field(total, 'outputTokens').int() == 5
	assert field(total, 'models').as_array().len == 1
	assert draft_count(root)! == 1
	assert 'failedUsage' !in usage_report(root, 'shop', sha('other'))!
	assert encode(read(root, 'shop', id)!) == before
}
