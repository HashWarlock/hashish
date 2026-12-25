module durable

import hashish.internal.chord
import hashish.internal.model { digest, encode, field, sha, str_field }
import json2
import os
import rand
import time

fn plan_test_actor() string {
	return 'editor@' + sha('summary viewer')
}

fn plan_edit(root string, id string, revision int, action string, fields map[string]json2.Any) ! {
	mut args := fields.clone()
	args['id'] = id
	args['revision'] = revision
	args['requestId'] = rand.uuid_v4()
	args['action'] = action
	apply(root, 'shop', plan_test_actor(), args)!
}

fn plan_room(root string, count int, text string) !string {
	id := rand.uuid_v4()
	plan_edit(root, id, 0, 'create', {
		'title': json2.Any('Shipment')
	})!
	for i in 0 .. count {
		plan_edit(root, id, i + 1, 'message', {
			'message': json2.Any(text)
		})!
	}
	return id
}

fn plan_place(root string, plan map[string]json2.Any, text string) ! {
	compact(root, 'shop', plan_test_actor(), {
		'id':               field(plan, 'id')
		'revision':         field(plan, 'revision')
		'requestId':        rand.uuid_v4()
		'action':           'compact'
		'message':          text
		'hash':             field(plan, 'hash')
		'keepRecentTokens': field(plan, 'keepRecentTokens')
	}, fn () ! {})!
}

fn checked_plan(root string, id string, revision int, keep int) !map[string]json2.Any {
	result := summary_plan(root, 'shop', id, revision, keep)!.as_map()
	assert result.len == 12
	assert str_field(result, 'product') == 'shop' && str_field(result, 'id') == id
	assert field(result, 'revision').int() == revision && field(result, 'keepRecentTokens').int() == keep
	mut plain := result.clone()
	plain.delete('hash')
	assert digest(plain) == str_field(result, 'hash')
	assert encode(result).len <= 65536
	previous := number(field(result, 'previousThrough'))!
	through := number(field(result, 'through'))!
	total := number(field(result, 'total'))!
	assert through == previous || (through > previous && through < total)
	items := field(result, 'entries').as_array()
	assert items.len == through - previous && items.len <= 100
	for i, item in items {
		row := item.as_map()
		assert row.len == 5
		assert field(row, 'id').int() == previous + i + 1
		assert str_field(row, 'role') in ['user', 'assistant']
		assert str_field(row, 'message') != ''
		assert number(field(row, 'revision'))! > 0
		validate_id(str_field(row, 'sourceId'))!
	}
	return result
}

fn test_summary_plan_empty_tiny_unicode_and_repeatable_digest() ! {
	root := os.join_path(os.temp_dir(), 'plans-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := plan_room(root, 0, '')!
	empty := checked_plan(root, id, 1, 1)!
	assert field(empty, 'total').int() == 0 && field(empty, 'estimatedTokens').int() == 0
	assert str_field(empty, 'previousSummary') == ''
	plan_edit(root, id, 1, 'message', {
		'message': json2.Any('abcdefg')
	})!
	one := checked_plan(root, id, 2, 1)!
	assert field(one, 'through').int() == 0 && field(one, 'retainedTokens').int() == 2
	plan_edit(root, id, 2, 'message', {
		'message': json2.Any('🛻🛻')
	})!
	plan_edit(root, id, 3, 'message', {
		'message': json2.Any('end')
	})!
	before := chord.metrics(root, 'shop')!
	for keep in [1, 2, 3, 4, 5, 20000] {
		plan := checked_plan(root, id, 4, keep)!
		assert field(plan, 'estimatedTokens').i64() == 5
		assert field(plan, 'through').int() == if keep == 1 {
			2
		} else if keep <= 3 {
			1
		} else {
			0
		}
		assert field(plan, 'retainedTokens').i64() == if keep == 1 {
			1
		} else if keep <= 3 {
			3
		} else {
			5
		}
		again := summary_plan(root, 'shop', id, 4, keep)!
		assert encode(again) == encode(plan)
	}
	assert chord.metrics(root, 'shop')! == before
	assert str_field(checked_plan(root, id, 4, 2)!, 'hash') != str_field(checked_plan(root, id, 4, 3)!, 'hash')
}

fn test_summary_plan_validates_scope_revision_queue_and_projected_fork_history() ! {
	root := os.join_path(os.temp_dir(), 'plans-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	parent := plan_room(root, 1, 'Original')!
	plan_edit(root, parent, 2, 'rename', {
		'title': json2.Any('Private title')
	})!
	plan_edit(root, parent, 3, 'message', {
		'message': json2.Any('Second')
	})!
	id := rand.uuid_v4()
	plan_edit(root, id, 0, 'fork', {
		'title':          json2.Any('Fork')
		'sourceId':       parent
		'sourceRevision': 4
	})!
	plan_edit(root, parent, 4, 'reset', {})!
	plan_edit(root, parent, 5, 'message', {
		'message': json2.Any('Future parent')
	})!
	for scope in ['other', '../shop', ''] {
		if _ := summary_plan(root, scope, id, 1, 1) {
			assert false
		}
	}
	for bad in ['invalid', rand.uuid_v4()] {
		if _ := summary_plan(root, 'shop', bad, 1, 1) {
			assert false
		}
	}
	for keep in [-1, 0, 20001, max_int] {
		if _ := summary_plan(root, 'shop', id, 1, keep) {
			assert false
		}
	}
	for revision in [-1, 0, 2, max_int] {
		if _ := summary_plan(root, 'shop', id, revision, 1) {
			assert false
		}
	}
	actor := plan_test_actor()
	task := rand.uuid_v4()
	generate(root, 'shop', actor, {
		'id':            json2.Any(id)
		'action':        'generate'
		'requestId':     task
		'revision':      1
		'provider':      'private-provider'
		'contextDigest': sha('private context')
		'policyDigest':  sha('private policy')
		'prompt':        'When?'
	})!
	if _ := summary_plan(root, 'shop', id, 2, 1) {
		assert false
	}
	lease := str_field(claim(root, 'shop', actor, id, task)!.as_map(), 'lease')
	preview(root, 'shop', actor, id, task, lease, 'private-model', 'Soon')!
	if _ := summary_plan(root, 'shop', id, 4, 1) {
		assert false
	}
	respond(root, 'shop', actor, id, task, lease, {
		'text':         json2.Any('Soon enough')
		'model':        'private-model'
		'inputTokens':  3000
		'outputTokens': 300
	})!
	plan_edit(root, id, 5, 'message', {
		'message': json2.Any('Keep me')
	})!
	if _ := summary_plan(root, 'shop', id, 5, 1) {
		assert false
	}
	plan := checked_plan(root, id, 6, 1)!
	items := field(plan, 'entries').as_array()
	assert items.map(str_field(it.as_map(), 'sourceId')) == [parent, parent, id, id]
	assert items.map(field(it.as_map(), 'revision').int()) == [2, 4, 2, 5]
	assert items.map(str_field(it.as_map(), 'role')) == ['user', 'user', 'user', 'assistant']
	assert items.map(str_field(it.as_map(), 'message')) == ['Original', 'Second', 'When?', 'Soon enough']
	assert field(plan, 'estimatedTokens').i64() == 13
	for secret in [actor, task, lease, 'private-model', 'private-provider', 'Private title',
		'Future parent', 'Keep me', 'inputTokens', 'outputTokens', sha('private context'),
		sha('private policy')] {
		assert !encode(plan).contains(secret)
	}
	plan_edit(root, id, 6, 'archive', {})!
	if _ := summary_plan(root, 'shop', id, 7, 1) {
		assert false
	}
}

fn test_summary_plan_partial_cuts_preserve_every_ordinal_across_forks() ! {
	root := os.join_path(os.temp_dir(), 'plans-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := plan_room(root, 213, 'abc')!
	for keep in [1, 112, 113, 114, 212, 213, 214, 20000] {
		plan := checked_plan(root, id, 214, keep)!
		actual := int_min(100, int_max(0, 213 - keep))
		assert field(plan, 'through').int() == actual
		assert field(plan, 'estimatedTokens').int() == 213
		assert field(plan, 'retainedTokens').int() == 213 - actual
	}
	first := checked_plan(root, id, 214, 1)!
	plan_place(root, first, 'abcdefg')!
	child := rand.uuid_v4()
	plan_edit(root, child, 0, 'fork', {
		'title':          json2.Any('Fork')
		'sourceId':       id
		'sourceRevision': 215
	})!
	plan_edit(root, id, 215, 'reset', {})!
	second := checked_plan(root, child, 1, 1)!
	assert field(second, 'previousThrough').int() == 100 && field(second, 'through').int() == 200
	assert str_field(second, 'previousSummary') == 'abcdefg'
	assert field(second, 'estimatedTokens').int() == 115 && field(second, 'retainedTokens').int() == 13
	plan_place(root, second, 'abc')!
	third := checked_plan(root, child, 2, 1)!
	assert field(third, 'previousThrough').int() == 200 && field(third, 'through').int() == 212
	assert field(third, 'estimatedTokens').int() == 14 && field(third, 'retainedTokens').int() == 1
	plan_place(root, third, 'abc')!
	done := checked_plan(root, child, 3, 1)!
	assert field(done, 'through').int() == 212 && field(done, 'previousThrough').int() == 212
	assert field(done, 'estimatedTokens').int() == 2 && field(done, 'retainedTokens').int() == 2
	assert field(done, 'entries').as_array().len == 0
}

fn test_summary_plan_encoded_byte_limit_and_corrupt_index_over_page_boundary() ! {
	root := os.join_path(os.temp_dir(), 'plans-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := plan_room(root, 30, 'A"'.repeat(2048))!
	plan := checked_plan(root, id, 31, 1)!
	through := field(plan, 'through').int()
	assert through > 0 && through < 16
	assert field(plan, 'estimatedTokens').i64() == 30 * compaction_estimate(4096)
	assert field(plan, 'retainedTokens').i64() == (30 - through) * compaction_estimate(4096)
	// A duplicate index target at the start of the second page would pass
	// validation within each page, but would silently omit ordinal 101.
	other := plan_room(root, 102, 'abc')!
	snapshot := chord.select_docs(root, 'shop', other, ['summary'])!
	mut summary := checked_summary(snapshot, 'shop')!
	summary['revision'] = 104
	chord.commit(root, 'shop', other, 103, rand.uuid_v4(), sha('duplicate-index'), {
		'summary':     json2.Any(summary)
		'message-101': 101
	}, [])!
	if _ := summary_plan(root, 'shop', other, 104, 1) {
		assert false
	}
	if _ := summary_token_sum(compaction_safe, 1) {
		assert false
	}
	if _ := summary_token_sum(-1, 1) {
		assert false
	}
}

fn test_summary_plan_rejects_a_retained_pointer_into_compacted_history() ! {
	root := os.join_path(os.temp_dir(), 'plans-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := plan_room(root, 2, 'old')!
	plan_edit(root, id, 3, 'message', {
		'message': json2.Any('new')
	})!
	plan_edit(root, id, 4, 'message', {
		'message': json2.Any('end')
	})!
	first := checked_plan(root, id, 5, 2)!
	assert field(first, 'through').int() == 2
	plan_place(root, first, 'summary')!
	later := checked_plan(root, id, 6, 1)!
	assert !encode(later).contains('old')
	snapshot := chord.select_docs(root, 'shop', id, ['summary'])!
	mut summary := checked_summary(snapshot, 'shop')!
	summary['revision'] = 7
	chord.commit(root, 'shop', id, 6, rand.uuid_v4(), sha('covered-index'), {
		'summary':   json2.Any(summary)
		'message-3': 3
	}, [])!
	if _ := summary_plan(root, 'shop', id, 7, 1) {
		assert false
	}
	if _ := read_context(root, 'shop', id, 32768) {
		assert false
	}
	if _ := read_context_at(root, 'shop', id, 7, 32768) {
		assert false
	}
	assert !encode(read_context_at(root, 'shop', id, 6, 32768)!).contains('old')
}

fn test_pressure_uses_the_full_revision_and_never_consumes_the_prompt() ! {
	root := os.join_path(os.temp_dir(), 'pressure-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	// The text alone exceeds 32 KiB. The review page ends first, while
	// the rest of the conversation still determines the decision.
	id := plan_room(root, 128, 'abc de '.repeat(40))!
	policy := CompactionPolicy{ reserve_tokens: 10, keep_recent_tokens: 2240, background_tokens: 1 }
	before := chord.metrics(root, 'shop')!
	result := context_pressure(root, 'shop', id, 129, '📦📦', 10251, policy)!
	assert result == ContextPressure{'blocking', 10240, 2, 10242, 100, 0, 128}
	plan := checked_plan(root, id, 129, 2240)!
	assert field(plan, 'through').int() == result.through
	assert field(plan, 'estimatedTokens').i64() == result.history_tokens
	for prompt in ['', '   ', 'a'.repeat(4097), '📦'.repeat(1025), 'GH_TOKEN=synthetic'] {
		if _ := context_pressure(root, 'shop', id, 129, prompt, 10251, policy) { assert false }
	}
	if _ := context_pressure(root, 'shop', id, 130, 'next', 10251, policy) { assert false }
	if _ := context_pressure(root, 'shop', id, 129, 'next', 2249, policy) { assert false }
	assert chord.metrics(root, 'shop')! == before
	plan_edit(root, id, 129, 'reset', {})!
	assert context_pressure(root, 'shop', id, 129, '📦📦', 10251, policy)! == result
	assert context_pressure(root, 'shop', id, 130, 'next', 10251, policy)! == ContextPressure{'ready', 0, 2, 2, 0, 0, 0}
}

fn test_context_pressure_benchmark() ! {
	if os.getenv('HASHISH_PRESSURE_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'pressure-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := plan_room(root, 128, 'abc de '.repeat(6))!
	policy := CompactionPolicy{ reserve_tokens: 10, keep_recent_tokens: 336, background_tokens: 10 }
	mut ns := []i64{cap: 100}
	for round in 0 .. 110 {
		timer := time.new_stopwatch()
		result := context_pressure(root, 'shop', id, 129, 'Next steps', 1548, policy)!
		elapsed := timer.elapsed().nanoseconds()
		assert result == ContextPressure{'blocking', 1536, 3, 1539, 100, 0, 128}
		if round >= 10 { ns << elapsed }
	}
	mut sorted := ns.clone()
	sorted.sort()
	println(encode(json2.Any({
		'messages':        json2.Any(128)
		'covered':         100
		'estimatedTokens': 1539
		'warmup':          10
		'samples':         ns.len
		'ns':              json2.Any(ns.map(json2.Any(it)))
		'p50Ns':           sorted[49]
		'p95Ns':           sorted[94]
		'p99Ns':           sorted[98]
	})))
}

fn test_summary_plan_benchmark() ! {
	if os.getenv('HASHISH_SUMMARY_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'plans-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := plan_room(root, 128, 'abc de '.repeat(6))!
	mut ns := []i64{cap: 100}
	for round in 0 .. 110 {
		timer := time.new_stopwatch()
		result := summary_plan(root, 'shop', id, 129, 336)!
		elapsed := timer.elapsed().nanoseconds()
		assert field(result.as_map(), 'through').int() == 100
		assert field(result.as_map(), 'retainedTokens').int() == 336
		if round >= 10 { ns << elapsed }
	}
	mut sorted := ns.clone()
	sorted.sort()
	println(encode(json2.Any({
		'messages': json2.Any(128)
		'covered':  100
		'warmup':   10
		'samples':  ns.len
		'ns':       json2.Any(ns.map(json2.Any(it)))
		'p50Ns':    sorted[49]
		'p95Ns':    sorted[94]
		'p99Ns':    sorted[98]
	})))
}
