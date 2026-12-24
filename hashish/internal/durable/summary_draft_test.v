module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, sha, str_field, valid_read_consent }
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
	d := prepare_draft(root, 'shop', draft_author, draft_pin, args, draft_allow)!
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
	next := prepare_draft(root, 'shop', draft_author, draft_pin, changed, draft_allow)!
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
	for i in 0 .. warmup + samples {
		args['requestId'] = rand.uuid_v4()
		timer := time.new_stopwatch()
		answer := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, draft_worker)!
		elapsed := timer.elapsed().nanoseconds()
		retry := time.new_stopwatch()
		cached := draft_summary(root, 'shop', draft_author, draft_pin, args, draft_allow, unexpected_draft)!
		replayed := retry.elapsed().nanoseconds()
		assert cached == answer && elapsed > 0 && replayed > 0
		if i >= warmup {
			ns << elapsed
			replay << replayed
		}
	}
	assert draft_count(root)! == warmup + samples
	mut batch := draft_times(ns)
	batch['messages'] = 4
	batch['covered'] = 3
	batch['warmup'] = warmup
	batch['samples'] = samples
	batch['replay'] = draft_times(replay)
	println(json2.encode(batch))
}
