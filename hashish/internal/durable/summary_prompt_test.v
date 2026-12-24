module durable

import hashish.internal.model { encode, field, sha, str_field }
import json2
import os
import rand

struct SummaryPromptFixture {
	revision string
	system   string
	cases    []SummaryPromptCase
}

struct SummaryPromptCase {
	name       string
	plan       map[string]json2.Any
	focus      string
	transcript string
	prompt     string
}

fn test_summary_prompt_matches_pinned_source() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-summary-prompt.json').to_string()
	fixture := json2.decode[SummaryPromptFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.cases.len == 8
	mut updates := 0
	mut focused := 0
	for sample in fixture.cases {
		parts := summary_source(sample.plan, sample.focus)!
		assert parts.len == 3
		assert str_field(parts, 'system') == fixture.system, sample.name
		transcript := str_field(parts, 'transcript')
		assert transcript == sample.transcript, sample.name
		prompt := '<conversation>\n' + transcript + '\n</conversation>\n\n' +
			str_field(parts, 'instructions')
		assert prompt == sample.prompt, sample.name
		if sample.focus != '' { focused++ }
		if str_field(sample.plan, 'previousSummary') != '' { updates++ }
	}
	assert focused == 5 && updates == 4
}

fn summary_prompt_plan() map[string]json2.Any {
	return {
		'previousThrough': json2.Any(2)
		'previousSummary': 'Prior decision'
		'through':         3
		'total':           4
		'entries':         [json2.Any({
			'id':      json2.Any(3)
			'role':    'assistant'
			'message': 'Visible answer'
		})]
	}
}

fn summary_prompt_reject(plan map[string]json2.Any, focus string) {
	if _ := summary_source(plan, focus) {
		assert false, 'Invalid summary source accepted'
	}
}

fn test_summary_prompt_validates_focus_before_rendering() ! {
	plan := summary_prompt_plan()
	limit := '📚'.repeat(64)
	source := summary_source(plan, limit)!
	assert str_field(source, 'instructions').ends_with('\n\nAdditional focus: ' + limit)
	for bad in [' ', '\u00a0\ufeff', 'a\rline', 'a\nline', 'a\tline', 'a\u0085line',
		'a\u2028line', 'a\u2029line', 'a\x00b', 'a\xff', limit + 'a', 'Bearer aaa.bbb.ccc',
		'{"nested":{"api_key":"private-value"}}'] {
		summary_prompt_reject(plan, bad)
	}
}

fn test_summary_prompt_rejects_invalid_cuts_and_messages() {
	base := summary_prompt_plan()
	for key in base.keys() {
		mut plan := summary_prompt_plan()
		plan.delete(key)
		summary_prompt_reject(plan, '')
	}
	for key, values in {
		'previousThrough': [json2.Any(-1), json2.Any(0), json2.Any(1), json2.Any(3)]
		'previousSummary': [json2.Any(3), json2.Any(''), json2.Any('  '), json2.Any('a'.repeat(1025)),
			json2.Any('Bearer aaa.bbb.ccc')]
		'through':         [json2.Any(2), json2.Any(4)]
		'total':           [json2.Any(3), json2.Any(2)]
		'entries':         [json2.Any(1), json2.Any([]json2.Any{}), json2.Any([json2.Any('text')])]
	} {
		for value in values {
			mut plan := summary_prompt_plan()
			plan[key] = value
			summary_prompt_reject(plan, '')
		}
	}
	for key, values in {
		'id':      [json2.Any(1), json2.Any(4), json2.Any('3')]
		'role':    [json2.Any('system'), json2.Any('toolResult'), json2.Any('User'), json2.Any('')]
		'message': [json2.Any(2), json2.Any(' '), json2.Any('a'.repeat(4097)),
			json2.Any('Bearer aaa.bbb.ccc')]
	} {
		for value in values {
			mut row := field(base, 'entries').as_array()[0].as_map().clone()
			row[key] = value
			mut plan := summary_prompt_plan()
			plan['entries'] = [json2.Any(row)]
			summary_prompt_reject(plan, '')
		}
	}
	mut many := []json2.Any{}
	for i in 0 .. 101 {
		many << json2.Any({
			'id':      json2.Any(i + 3)
			'role':    'user'
			'message': 'Next'
		})
	}
	mut large := base.clone()
	large['entries'] = many
	large['through'] = 103
	large['total'] = 104
	summary_prompt_reject(large, '')
}

fn test_summary_prompt_excludes_metadata_and_unreviewed_content() ! {
	mut plan := summary_prompt_plan()
	expected := summary_source(plan, '')!
	mut row := field(plan, 'entries').as_array()[0].as_map().clone()
	for key in ['actor', 'sourceId', 'attachments', 'content', 'model', 'payload', 'retained',
		'toolCalls', 'thinking', 'instructions'] {
		plan[key] = 'PRIVATE'
		row[key] = 'PRIVATE'
	}
	plan['entries'] = [json2.Any(row)]
	actual := summary_source(plan, '')!
	assert encode(actual) == encode(expected)
	assert !encode(actual).contains('PRIVATE')
}

fn test_summary_prompt_from_committed_plan() ! {
	root := os.join_path(os.temp_dir(), 'summary-prompt-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	actor := 'editor@' + sha('summary prompt reviewer')
	apply(root, 'shop', actor, {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  0
		'action':    'create'
		'title':     'Review'
	})!
	for i, text in ['Covered', 'Later', 'Retained'] {
		if i == 2 {
			first := summary_plan(root, 'shop', id, 3, 1)!.as_map()
			assert str_field(summary_source(first, '')!, 'transcript') == '[User]: Covered'
			compact(root, 'shop', actor, {
				'id':               json2.Any(id)
				'requestId':        rand.uuid_v4()
				'revision':         3
				'action':           'compact'
				'message':          'Decision'
				'hash':             field(first, 'hash')
				'keepRecentTokens': 1
			}, fn () ! {})!
		}
		apply(root, 'shop', actor, {
			'id':        json2.Any(id)
			'requestId': rand.uuid_v4()
			'revision':  if i == 2 { 4 } else { i + 1 }
			'action':    'message'
			'message':   text
		})!
	}
	updated := summary_plan(root, 'shop', id, 5, 1)!.as_map()
	parts := summary_source(updated, 'Review')!
	assert str_field(parts, 'transcript') == '[User]: The conversation history before this point was compacted into the following summary:\n\n<summary>\nDecision\n</summary>\n\n[User]: Later'
}
