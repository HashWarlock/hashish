module durable

import hashish.internal.chord
import hashish.internal.model { digest, field, sha, str_field }
import json2
import os
import rand

struct BlockingFixture {
	revision string
	cases    []BlockingCase
	pi_only  []BlockingHook
}

struct BlockingHook {
	mode    string
	outcome string
	phase   string
	placed  bool
}

struct BlockingCalls {
mut:
	transcripts []string
}

struct BlockingCase {
	name             string
	mode             string
	messages         []string
	prompt           string
	previous_summary string
	context_window   i64
	policy           CompactionPolicy
	estimated_tokens i64
	through          int
	first_kept       int
	transcript       string
	summary          string
	marker           string
	kept             []string
	resumed_tokens   i64
	outcome          string
	phase            string
}

fn blocking_history(root string, actor string, id string, row BlockingCase) !int {
	apply(root, 'shop', actor, {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  0
		'action':    'create'
		'title':     row.name
	})!
	mut revision := 1
	for index, message in row.messages {
		apply(root, 'shop', actor, {
			'id':        json2.Any(id)
			'requestId': rand.uuid_v4()
			'revision':  revision
			'action':    'message'
			'message':   message
		})!
		revision++
		if index == 1 && row.previous_summary != '' {
			plan := summary_plan(root, 'shop', id, revision, 1)!.as_map()
			assert field(plan, 'through').int() == 1
			compact(root, 'shop', actor, {
				'id':               json2.Any(id)
				'requestId':        rand.uuid_v4()
				'revision':         revision
				'action':           'compact'
				'hash':             field(plan, 'hash')
				'keepRecentTokens': 1
				'message':          row.previous_summary
			}, fn () ! {})!
			revision++
		}
	}
	return revision
}

fn check_blocking_case(root string, actor string, row BlockingCase) ! {
	id := rand.uuid_v4()
	revision := blocking_history(root, actor, id, row)!
	before := read_context_at(root, 'shop', id, revision, 32768)!
	pressure := context_pressure(root, 'shop', id, revision, row.prompt, row.context_window, row.policy)!
	assert pressure.status == 'blocking', row.name
	assert pressure.estimated_tokens == row.estimated_tokens, row.name
	assert pressure.through == row.through, row.name
	plan := summary_plan(root, 'shop', id, revision, int(row.policy.keep_recent_tokens))!.as_map()
	assert field(plan, 'through').int() == row.through, row.name
	request := rand.uuid_v4()
	args := {
		'id':          json2.Any(id)
		'revision':    revision
		'requestId':   request
		'prompt':      row.prompt
		'provider':    'local_reply'
		'autoCompact': json2.Any({
			'hash':  field(plan, 'hash')
			'share': true
		})
	}
	mut calls := &BlockingCalls{}
	hooks := AutoSummary{
		allowed:        true
		pin:            sha('approved')
		context_window: row.context_window
		policy:         row.policy
		guard:          fn () ! {}
		packet:         fn (room map[string]json2.Any, _ []json2.Any) !string {
			return digest(room)
		}
		invoke:         fn [mut calls, row] (input map[string]json2.Any) !json2.Any {
			calls.transcripts << str_field(field(input, 'context').as_map(), 'transcript')
			if row.mode == 'error' { return error('Model unavailable') }
			if row.mode == 'abort' { return error('Cancelled') }
			return {
				'text':         json2.Any(if row.mode == 'blank' { '  ' } else { row.summary })
				'model':        json2.Any('local')
				'inputTokens':  3
				'outputTokens': 1
			}
		}
	}
	ack := auto_compact(root, 'shop', actor, args, hooks) or {
		assert row.phase == 'terminal', row.name + ' ' + err.msg()
		assert row.outcome == if row.mode == 'abort' { 'aborted' } else { 'failed' }
		assert calls.transcripts == [row.transcript], row.name
		assert watch(root, 'shop', id, revision, 2)!.len == 0
		assert read_context_at(root, 'shop', id, revision, 32768)! == before
		return
	}
	assert calls.transcripts == [row.transcript], row.name
	assert row.phase == 'request' && row.outcome == 'completed' && row.mode == 'success'
	assert field(ack.as_map(), 'revision').int() == revision + 2
	assert str_field(ack.as_map(), 'taskId') == request
	assert read_context_at(root, 'shop', id, revision, 32768)! == before
	events := watch(root, 'shop', id, revision, 3)!
	assert events.len == 2
	assert str_field(events[0].as_map(), 'action') == 'compact'
	assert field(events[0].as_map(), 'through').int() == row.through
	assert str_field(events[1].as_map(), 'action') == 'generate'
	// Vroom includes the creation event at revision one. All following
	// message positions correspond to the pinned Pi journal with that offset.
	mid := read_context_at(root, 'shop', id, revision + 1, 32768)!.as_map()
	note := field(mid, 'contextSummary').as_map()
	assert str_field(note, 'message') == row.summary
	assert field(note, 'through').int() == row.through
	assert summary_prefix_text + str_field(note, 'message') + summary_suffix_text == row.marker
	retained := field(mid, 'entries').as_array()
	assert retained.map(str_field(it.as_map(), 'message')) == row.kept, row.name
	assert field(retained[0].as_map(), 'revision').int() == row.first_kept + 1, row.name
	resumed := context_pressure(root, 'shop', id, revision + 1, row.prompt, row.context_window, row.policy)!
	assert resumed.status == 'ready' && resumed.estimated_tokens == row.resumed_tokens, row.name
	committed := chord.read(root, 'shop', id)!
	task := field(committed.docs, 'task-' + request).as_map()
	assert field(task, 'inputRevision').int() == revision + 1
	assert str_field(task, 'contextDigest') == digest(mid)
	assert str_field(task, 'prompt') == row.prompt
}

fn test_blocking_summary_matches_pinned_child_and_resumed_preparation() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-auto-summary.json').to_string()
	fixture := json2.decode[BlockingFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.cases.len == 14
	root := os.join_path(os.temp_dir(), 'blocking-summary-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'editor@' + sha('summary reviewer')
	mut counts := map[string]int{}
	for row in fixture.cases {
		check_blocking_case(root, actor, row)!
		counts[row.mode]++
	}
	assert counts == {'success': 8, 'error': 2, 'abort': 2, 'blank': 2}
	// Pi alone exercises extension-supplied summaries and declines.
	assert fixture.pi_only == [BlockingHook{'decline', 'completed', 'request', false},
		BlockingHook{'supplied', 'completed', 'request', true}]
}
