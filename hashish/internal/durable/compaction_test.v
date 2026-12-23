module durable

import encoding.utf8
import hashish.internal.model { encode }
import json2
import math

struct CompactionFixture {
	revision  string
	policies  []CompactionPolicyCase
	views     []CompactionViewCase
	samples   []CompactionSample
	summaries []CompactionSummary
	limits    []CompactionLimit
}

struct CompactionPolicyCase {
	harness      CompactionSettings
	conversation CompactionSettings
	expected     CompactionPolicy
}

struct CompactionViewCase {
	name       string
	head       bool
	entries    []CompactionEntry
	extra      []json2.Any
	tokens     i64
	prefix     int
	summarized []json2.Any
	checks     []CompactionPlan
	triggers   [][]string
}

struct CompactionSample {
	messages []json2.Any
	tokens   []i64
	expected string
}

struct CompactionSummary {
	message  json2.Any
	expected string
}

struct CompactionLimit {
	reserve     i64
	model_limit i64
	expected    i64
}

fn test_compaction_decisions_match_pinned_source() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-compaction.json').to_string()
	fixture := json2.decode[CompactionFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.policies.len == 56
	assert fixture.views.len == 26
	assert fixture.samples.len == 16
	assert fixture.summaries.len == 10
	assert fixture.limits.len == 40
	for i, c in fixture.policies {
		got := compaction_policy(c.harness, c.conversation, 'local', 'chat')!
		assert got == c.expected, 'Policy ' + i.str()
	}
	for v in fixture.views {
		compaction_check_view(v)!
	}
	for i, sample in fixture.samples {
		assert sample.messages.len == sample.tokens.len
		for j, msg in sample.messages {
			n := compaction_estimate_message_tokens(msg)!
			assert n == sample.tokens[j], 'Token estimate ' + i.str() + '/' + j.str()
		}
		text := compaction_serialize_conversation(sample.messages)!
		assert text == sample.expected, 'Serialized transcript ' + i.str()
	}
	for sample in fixture.summaries {
		output := compaction_summary_text(sample.message) or { '' }
		assert output == sample.expected
	}
	valid := compaction_view([
		CompactionEntry{ id: 1, messages: [compaction_user('first')] },
		CompactionEntry{ id: 2, messages: [compaction_user('last')] },
	], false)!
	for example in fixture.limits {
		policy := CompactionPolicy{ reserve_tokens: example.reserve, keep_recent_tokens: 1 }
		plan := compaction_plan(valid, policy, example.model_limit)!
		assert plan.cut == 1
		assert plan.max_tokens == example.expected
	}
}

fn compaction_check_view(v CompactionViewCase) ! {
	view := compaction_view(v.entries, v.head)!
	size := compaction_estimate_context(view, v.extra)!
	assert size == v.tokens, v.name
	prefix := compaction_summarized_messages(view, v.prefix)!
	assert encode(json2.Any(prefix)) == encode(json2.Any(v.summarized)), v.name
	assert v.checks.len == 10
	for i, keep in [0, 1, 4, 12, 40, 100, 150, 250, 2000, 100000] {
		plan := compaction_plan(view, CompactionPolicy{ reserve_tokens: 0, keep_recent_tokens: keep }, 0)!
		assert plan == v.checks[i], v.name + ' keep ' + keep.str()
	}
	assert v.triggers.len == 3
	for i, triggers in v.triggers {
		assert triggers.len == 7
		policy := CompactionPolicy{
			enabled:            i != 2
			reserve_tokens:     17
			keep_recent_tokens: 1
			background_tokens:  if i == 1 { i64(0) } else { i64(9) }
		}
		for j, window in [i64(0), size + 16, size + 17, size + 18, size + 25, size + 26, size + 27] {
			trigger := compaction_threshold(view, v.extra, window, policy)!
			assert trigger == triggers[j], v.name + ' threshold ' + i.str() + '/' + j.str()
		}
	}
}

fn compaction_user(content string) json2.Any {
	return {
		'role':    json2.Any('user')
		'content': content
	}
}

fn test_compaction_invalid_inputs_and_cut_bounds() ! {
	valid := CompactionEntry{ id: 1, messages: [compaction_user('value')] }
	view := compaction_view([valid], false)!
	for bad in [-1, 2, max_int] {
		if _ := compaction_summarized_messages(view, bad) {
			assert false
		}
	}
	if _ := compaction_view([], true) {
		assert false
	}
	if _ := compaction_view([valid, valid], false) {
		assert false
	}
	if _ := compaction_view([valid, valid], true) {
		assert false
	}
	if _ := compaction_view([CompactionEntry{ id: 0 }], false) {
		assert false
	}
	if _ := compaction_view([CompactionEntry{ id: 2 }, valid], false) {
		assert false
	}
	if _ := compaction_view([CompactionEntry{ id: 1, baseline: true }], true) {
		assert false
	}
	for invalid in [i64(-1), compaction_safe + 1] {
		bad := CompactionSettings{ defaults: CompactionOverride{ reserve_tokens: invalid } }
		if _ := compaction_policy(bad, CompactionSettings{}, 'local', 'chat') {
			assert false
		}
		if _ := compaction_select_cut(view, invalid) {
			assert false
		}
		if _ := compaction_plan(view, CompactionPolicy{ keep_recent_tokens: invalid }, 0) {
			assert false
		}
	}
	for bad in [json2.Any(json2.null), compaction_user([u8(0xff)].bytestr()), json2.Any({
		'role':    json2.Any('user')
		'content': math.nan()
	}), json2.Any({
		'role':    json2.Any('assistant')
		'content': 'unexpected'
	}), json2.Any({
		'role':    json2.Any('toolResult')
		'content': []json2.Any{}
	}), json2.Any({
		'role':    json2.Any('unknown')
		'content': 'private'
	})] {
		if _ := compaction_estimate_message_tokens(bad) {
			assert false
		}
		if _ := compaction_serialize_conversation([bad]) {
			assert false
		}
	}
	mut nested := compaction_user('nested')
	for _ in 0 .. 33 { nested = json2.Any([nested]) }
	if _ := compaction_estimate_message_tokens(nested) {
		assert false
	}
}

fn test_compaction_utf16_boundary_keeps_complete_unicode_scalars() {
	text := 'a'.repeat(1999) + '🐝' + 'b'
	out := compaction_truncate(text)
	assert utf8.validate_str(out)
	assert out == 'a'.repeat(1999) + '\n\n[... 3 more characters truncated]'
}

fn test_compaction_retains_independent_inputs_and_prefixes() ! {
	mut source := {
		'role':    json2.Any('user')
		'content': 'original'
	}
	view := compaction_view([CompactionEntry{ id: 1, messages: [json2.Any(source)] }], false)!
	source['content'] = 'changed'
	prefix := compaction_summarized_messages(view, 1)!
	mut returned := prefix[0].as_map()
	assert returned['content']!.str() == 'original'
	returned['content'] = 'updated'
	again := compaction_summarized_messages(view, 1)!
	assert compaction_serialize_conversation(again)! == '[User]: original'
}
