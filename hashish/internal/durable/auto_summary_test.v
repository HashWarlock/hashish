module durable

import hashish.internal.chord
import hashish.internal.model { digest, encode, field, sha, str_field }
import json2
import os
import rand
import time

const auto_user = sha('reviewer')
const auto_author = 'editor@' + auto_user

fn auto_allow() ! {}

fn auto_packet(room map[string]json2.Any, _ []json2.Any) !string {
	return digest(room)
}

fn auto_answer(input map[string]json2.Any) !json2.Any {
	assert input.len == 3
	assert !encode(input).contains('Private pending question')
	assert !encode(input).contains('Retain this')
	assert str_field(field(input, 'context').as_map(), 'purpose') == 'summary'
	return {
		'text':         json2.Any('Check the dispatch window.')
		'model':        json2.Any('local')
		'inputTokens':  120
		'outputTokens': 9
	}
}

fn auto_unexpected(_ map[string]json2.Any) !json2.Any {
	assert false, 'Duplicate or unauthorized model call'
	return error('Unexpected dispatch')
}

fn auto_hooks() AutoSummary {
	return AutoSummary{
		allowed:        true
		pin:            sha('reviewed')
		context_window: 128
		policy:         CompactionPolicy{true, 20, 30, 10}
		guard:          auto_allow
		packet:         auto_packet
		invoke:         auto_answer
	}
}

fn auto_setup(root string) !map[string]json2.Any {
	id := rand.uuid_v4()
	apply(root, 'shop', auto_author, {
		'id':        json2.Any(id)
		'action':    'create'
		'title':     'Shipment review'
		'requestId': rand.uuid_v4()
		'revision':  0
	})!
	for i in 1 .. 5 {
		apply(root, 'shop', auto_author, {
			'id':        json2.Any(id)
			'action':    json2.Any('message')
			'message':   if i == 4 { 'Retain this'.repeat(10) } else { 'Dispatch record'.repeat(7) }
			'requestId': rand.uuid_v4()
			'revision':  i
		})!
	}
	plan := summary_plan(root, 'shop', id, 5, 30)!.as_map()
	assert field(plan, 'through').int() == 3
	return {
		'id':          json2.Any(id)
		'requestId':   rand.uuid_v4()
		'revision':    5
		'prompt':      'Private pending question'
		'provider':    'local_reply'
		'autoCompact': json2.Any({
			'hash':  field(plan, 'hash')
			'share': true
		})
	}
}

fn auto_charges(root string) !int {
	return number(field(usage(root, 'shop', auto_user)!.as_map(), 'responses'))!
}

fn test_auto_summary_recovery_before_publication_and_after_lost_reply() ! {
	root := os.join_path(os.temp_dir(), 'automatic-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := auto_setup(root)!
	id := str_field(args, 'id')
	task := str_field(args, 'requestId')
	before := chord.read(root, 'shop', id)!
	// A stopped host after a valid private result leaves no shared entry.
	fail_after := AutoSummary{
		...auto_hooks()
		packet: fn (room map[string]json2.Any, _ []json2.Any) !string {
			if 'contextSummary' in room { return error('Packet unavailable') }
			return digest(room)
		}
	}
	if _ := auto_compact(root, 'shop', auto_author, args, fail_after) {
		assert false
	}
	assert auto_charges(root)! == 1
	assert chord.read(root, 'shop', id)! == before
	recover := AutoSummary{ ...auto_hooks(), invoke: auto_unexpected }
	mut wrong := args.clone()
	wrong['prompt'] = 'Different question'
	if _ := auto_compact(root, 'shop', auto_author, wrong, recover) {
		assert false
	}
	assert chord.read(root, 'shop', id)! == before
	ack := auto_compact(root, 'shop', auto_author, args, recover)!
	assert field(ack.as_map(), 'revision').int() == 7
	assert str_field(ack.as_map(), 'taskId') == task
	old := read_context_at(root, 'shop', id, 5, 32768)!
	mid := read_context_at(root, 'shop', id, 6, 32768)!
	live := read_context_at(root, 'shop', id, 7, 32768)!
	assert 'contextSummary' !in old.as_map()
	assert field(mid.as_map(), 'entries').as_array().len == 1
	assert field(live.as_map(), 'entries').as_array().len == 2
	assert !encode(mid).contains('Private pending question')
	assert encode(live).contains('Private pending question')
	assert !encode(mid).contains('Dispatch record')
	assert !encode(live).contains('autoCompact')
	committed := chord.read(root, 'shop', id)!
	row := field(committed.docs, 'task-' + task).as_map()
	assert field(row, 'inputRevision').int() == 6
	assert str_field(row, 'contextDigest') == digest(mid)
	assert field(field(committed.docs, 'entry-6').as_map(), 'automatic') == json2.Any(true)
	assert auto_compact(root, 'shop', auto_author, args, recover)! == ack
	if _ := auto_compact(root, 'shop', auto_author, wrong, recover) {
		assert false
	}
	if _ := auto_compact(root, 'shop', 'other@' + auto_user, args, recover) {
		assert false
	}
	if _ := auto_compact(root, 'shop', auto_author, args, AutoSummary{ ...recover, pin: sha('changed') }) {
		assert false
	}
	assert chord.read(root, 'shop', id)! == committed
	assert auto_charges(root)! == 1
}

fn test_auto_summary_rechecks_catalog_in_transaction_and_rejects_other_actions() ! {
	root := os.join_path(os.temp_dir(), 'automatic-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := auto_setup(root)!
	id := str_field(args, 'id')
	before := chord.read(root, 'shop', id)!
	recover := AutoSummary{ ...auto_hooks(), invoke: auto_unexpected }
	for key in ['focus', 'wakeAt', 'attachments', 'includeTools', 'waitForRelease', 'afterTaskId',
		'allowDraftRetry', 'runThinkingLevel', 'policyDigest', 'action', 'contextDigest'] {
		mut invalid := args.clone()
		invalid[key] = 'unexpected'
		if _ := auto_compact(root, 'shop', auto_author, invalid, recover) {
			assert false
		}
	}
	if _ := auto_compact(root, 'shop', auto_author, args, AutoSummary{ ...recover, allowed: false }) {
		assert false
	}
	assert auto_charges(root)! == 0
	// The second lookup of the original packet occurs under the writer
	// lock after both new revisions have been staged.
	flag := os.join_path(root, 'changed')
	torn := AutoSummary{
		...auto_hooks()
		packet: fn [flag] (room map[string]json2.Any, _ []json2.Any) !string {
			if 'contextSummary' in room {
				os.write_file(flag, 'test')!
			} else if os.exists(flag) {
				return sha('catalog edited during commit')
			}
			return digest(room)
		}
	}
	if _ := auto_compact(root, 'shop', auto_author, args, torn) {
		assert false
	}
	assert os.exists(flag)
	assert chord.read(root, 'shop', id)! == before
	assert auto_charges(root)! == 1
	assert field(auto_compact(root, 'shop', auto_author, args, recover)!.as_map(), 'revision').int() == 7
	assert auto_charges(root)! == 1
}

fn test_auto_summary_declines_an_intervening_edit_at_inference() ! {
	root := os.join_path(os.temp_dir(), 'automatic-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	args := auto_setup(root)!
	id := str_field(args, 'id')
	hooks := AutoSummary{
		...auto_hooks()
		invoke: fn [root, id] (input map[string]json2.Any) !json2.Any {
			apply(root, 'shop', auto_author, {
				'id':        json2.Any(id)
				'action':    json2.Any('message')
				'message':   'A concurrent decision.'
				'requestId': rand.uuid_v4()
				'revision':  5
			})!
			return auto_answer(input)
		}
	}
	if _ := auto_compact(root, 'shop', auto_author, args, hooks) {
		assert false
	}
	result := read(root, 'shop', id)!
	assert field(result.as_map(), 'revision').int() == 6
	assert encode(result).contains('A concurrent decision.')
	assert !encode(result).contains('Private pending question')
	assert !encode(result).contains('Check the dispatch window.')
	assert auto_charges(root)! == 0
}

fn auto_series(ns []i64) json2.Any {
	mut sorted := ns.clone()
	sorted.sort()
	return {
		'ns':    json2.Any(ns.map(json2.Any(it)))
		'p50Ns': json2.Any(sorted[49])
		'p95Ns': json2.Any(sorted[94])
		'p99Ns': json2.Any(sorted[98])
	}
}

fn test_auto_summary_benchmark() ! {
	if os.getenv('HASHISH_AUTO_SUMMARY_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'automatic-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut fresh := []i64{cap: 100}
	mut replay := []i64{cap: 100}
	hooks := auto_hooks()
	repeat := AutoSummary{ ...hooks, invoke: auto_unexpected }
	for i in 0 .. 110 {
		args := auto_setup(root)!
		timer := time.new_stopwatch()
		ack := auto_compact(root, 'shop', auto_author, args, hooks)!
		first := timer.elapsed().nanoseconds()
		again := time.new_stopwatch()
		same := auto_compact(root, 'shop', auto_author, args, repeat)!
		second := again.elapsed().nanoseconds()
		assert ack == same && field(ack.as_map(), 'revision').int() == 7
		if i >= 10 {
			fresh << first
			replay << second
		}
	}
	assert auto_charges(root)! == 110
	println(encode(json2.Any({
		'messages': json2.Any(4)
		'covered':  3
		'warmup':   10
		'samples':  fresh.len
		'resume':   auto_series(fresh)
		'replay':   auto_series(replay)
	})))
}
