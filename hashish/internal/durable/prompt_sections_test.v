module durable

import hashish.internal.model { encode, field, parse_json, str_field }
import json2
import sdk.extension.prompt
import time
import os

fn prompt_pairs(items map[string]string) []json2.Any {
	mut pairs := []json2.Any{}
	for key, value in items {
		pairs << json2.Any([json2.Any(key), json2.Any(value)])
	}
	return pairs
}

fn test_prompt_replay_and_planning_matches_pinned_transcript() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-prompt-sections.json').to_string()
	examples := parse_json(raw)!.as_map()
	assert str_field(examples, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert str_field(examples, 'ai') == 'e9bec79f8c23b422b8baa542d126e1431c03b0cb'
	cases := field(examples, 'cases').as_array()
	tool_sets := field(examples, 'toolSets').as_array()
	assert cases.len == 36
	mut total := 0
	mut changes := 0
	mut baselines := 0
	for example in cases {
		item := example.as_map()
		messages := field(item, 'messages').as_array()
		shown := prompt_state(messages)!
		assert encode(prompt_pairs(shown.sections)) == encode(field(item, 'shown'))
		mut results := []prompt.SectionResult{}
		for spec in field(item, 'sections').as_array() {
			s := spec.as_map()
			results << prompt.SectionResult{
				key:     str_field(s, 'key')
				tag:     'tag' !in s || field(s, 'tag').bool()
				text:    str_field(s, 'value')
				outcome: if field(s, 'fail').bool() {
					prompt.Outcome.failed
				} else if field(s, 'omit').bool() {
					prompt.Outcome.omitted
				} else {
					prompt.Outcome.text
				}
			}
		}
		rendered := prompt.render(shown.sections, results)!
		assert encode(prompt_pairs(rendered.desired)) == encode(field(item, 'desired'))
		assert rendered.failed == field(item, 'reports').as_array().map(it.str())
		for plan in field(item, 'plans').as_array() {
			total++
			p := plan.as_map()
			head := field(p, 'head').int()
			mut view := {
				'messages': json2.Any(messages)
				'entries':  field(p, 'entries')
			}
			if head > 0 {
				view['head'] = field(p, 'entries').as_array()[0]
			}
			expected := field(p, 'draft')
			actual := prompt_draft(view, rendered.desired, tool_sets[field(p, 'k').int()].as_array(), field(p, 'timestamp').i64())!
			assert !encode(actual).contains('privateSession')
			if actual is json2.Null {
				assert expected is json2.Null
				continue
			}
			changes++
			// Section patch, removal and addition order are observable.
			want := expected.as_map()
			got := actual.as_map()
			assert got.len == want.len
			assert encode(field(got, 'edits')) == encode(field(want, 'edits'))
			msg := field(got, 'model').as_array()[0]
			target := field(want, 'model').as_array()[0].as_map()
			m := msg.as_map()
			assert m.len == target.len
			for key, value in target {
				assert key in m
				assert encode(field(m, key)) == encode(value), 'plan ${total}: ${key}'
			}
			base, _ := prompt_baseline(view)!
			if base { baselines++ }
			mut after := if base { []json2.Any{} } else { messages.clone() }
			after << msg
			applied := prompt_state(after)!
			assert encode(prompt_pairs(applied.sections)) == encode(field(p, 'finalSections'))
			assert applied.tools.keys() == field(p, 'finalTools').as_array().map(it.str())
		}
	}
	assert total == 540 && changes == 535 && baselines == 300
}

fn test_prompt_abort_and_invalid_declarations_are_rejected() ! {
	for results in [
		[prompt.SectionResult{ key: 'x', outcome: .cancelled }],
		[prompt.SectionResult{ key: 'bad>tag' }],
		[prompt.SectionResult{ key: 'a' }, prompt.SectionResult{ key: 'a' }],
	] {
		if _ := prompt.render({}, results) {
			assert false
		}
	}
	view := context_range([], true)!.view()!
	good := parse_json('{"name":"safe","description":"Read","parameters":{"type":"object"}}')!
	for tools in [[good, good], [json2.Any('bad')],
		[parse_json('{"name":"bad","description":"no schema"}')!]] {
		if _ := prompt_draft(view, {}, tools, 0) {
			assert false
		}
	}
	if _ := prompt_draft(view, {}, [], -1) {
		assert false
	}
	if _ := prompt_state([parse_json('{"role":"system","sections":{"x":1}}')!]) {
		assert false
	}
}

fn test_prompt_draft_uses_current_range_and_detaches_nested_tools() ! {
	tool := parse_json('{"name":"read","description":"Read","parameters":{"type":"object","properties":{"id":{"type":"integer"}}}}')!
	mut range := context_range([], true)!
	first := prompt_draft(range.view()!, {
		'team': 'dispatch'
	}, [tool], 1)!.as_map()
	assert 'model' in first
	range = range.advance([json2.Any({
		'id':    json2.Any(1)
		'kind':  'pi.system'
		'model': field(first, 'model')
	})])!
	unchanged := prompt_draft(range.view()!, {
		'team': 'dispatch'
	}, [tool], 2)!
	assert unchanged is json2.Null
	drop := prompt_draft(range.view()!, {}, [], 3)!
	assert encode(drop).contains('"sections":{"team":null}')
	assert encode(drop).contains('"toolsRemoved":[{"name":"read"}]')
	mut params := field(tool.as_map(), 'parameters').as_map()
	params['corrupt'] = true
	assert !encode(first).contains('corrupt')
}

fn test_prompt_baseline_after_retain_earlier_system_entries() ! {
	old := parse_json('{"id":1,"kind":"pi.system","model":[{"role":"system","content":"","sections":{"team":"dispatch"}}]}')!
	ask := parse_json('{"id":2,"kind":"entry","model":[{"role":"user","content":"Next"}]}')!
	head := parse_json('{"id":3,"kind":"summary","head":1,"model":[{"role":"user","content":"Summary"}]}')!
	mut range := context_range([old, ask, head], true)!
	mut view := range.view()!
	desired := {
		'team': 'dispatch'
	}
	mut baseline := prompt_draft(view, desired, [], 2)!.as_map().clone()
	assert field(baseline, 'edits').as_array().len == 1
	assert field(field(baseline, 'edits').as_array()[0].as_map(), 'target').int() == 1
	baseline['kind'] = 'pi.system'
	baseline['id'] = 4
	range = range.advance([json2.Any(baseline)])!
	assert prompt_draft(range.view()!, desired, [], 3)! is json2.Null
	view['entries'] = [head, old, ask, head]
	if _ := prompt_draft(view, desired, [], 2) {
		assert false
	}
}

fn test_prompt_plan_timing() ! {
	if os.getenv('HASHISH_PROMPT_SECTIONS_BENCH') != '1' { return }
	mut messages := []json2.Any{}
	mut entries := []json2.Any{}
	mut tools := []json2.Any{}
	mut desired := map[string]string{}
	for i in 0 .. 64 {
		key := 'service-' + i.str()
		desired[key] = if i % 4 == 0 { 'updated' } else { 'original' }
		old := json2.Any({
			'name':        json2.Any(key)
			'description': 'Find a product'
			'parameters':  parse_json('{"type":"object","properties":{"id":{"type":"string"}}}')!
		})
		messages << json2.Any({
			'role':       json2.Any('system')
			'content':    ''
			'sections':   json2.Any({
				key: json2.Any('original')
			})
			'toolsAdded': [old]
		})
		entries << json2.Any({
			'id':   json2.Any(i + 1)
			'kind': 'pi.system'
		})
		if i % 8 == 0 {
			mut changed := old.as_map().clone()
			changed['description'] = 'Read product'
			tools << json2.Any(changed)
		} else {
			tools << old
		}
	}
	view := {
		'entries':  json2.Any(entries)
		'messages': json2.Any(messages)
	}
	mut ns := []i64{cap: 100}
	for i in 0 .. 110 {
		timer := time.new_stopwatch()
		result := prompt_draft(view, desired, tools, 71)!
		elapsed := timer.elapsed().nanoseconds()
		payload := field(result.as_map(), 'model').as_array()[0].as_map()
		assert field(payload, 'sections').as_map().len == 16
		assert field(payload, 'toolsAdded').as_array().len == 8
		assert field(payload, 'toolsRemoved').as_array().len == 8
		if i >= 10 { ns << elapsed }
	}
	mut sorted := ns.clone()
	sorted.sort()
	println(encode(json2.Any({
		'messages':     json2.Any(64)
		'tools':        64
		'updates':      16
		'replacements': 8
		'warmup':       10
		'samples':      100
		'ns':           json2.Any(ns.map(json2.Any(it)))
		'p50Ns':        sorted[49]
		'p95Ns':        sorted[94]
		'p99Ns':        sorted[98]
	})))
}
