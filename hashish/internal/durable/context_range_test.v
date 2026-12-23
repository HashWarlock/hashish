module durable

import hashish.internal.model { digest, encode, field, parse_json, str_field }
import json2
import os
import time

fn test_context_active_ranges_against_pi() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-context-range.json').to_string()
	obj := parse_json(raw)!.as_map()
	assert str_field(obj, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(obj, 'cases').as_array()
	assert cases.len == 24
	mut checks := 0
	mut lookups := 0
	for example in cases {
		test := example.as_map()
		label := str_field(test, 'name')
		batches := field(test, 'batches').as_array()
		states := field(test, 'states').as_array()
		assert batches.len == states.len
		mut r := context_range(batches[0].as_array(), field(test, 'current').bool())!
		for i, state in states {
			checks++
			if state is json2.Null {
				if _ := r.advance(batches[i].as_array()) {
					assert false, label
				}
				continue
			}
			if i > 0 { r = r.advance(batches[i].as_array())! }
			expected := field(state.as_map(), 'view')
			actual := r.view()!
			assert digest(actual) == digest(expected), '${label} ${i}: ${encode(actual)} expected ${encode(expected)}'
			for probe in field(state.as_map(), 'probes').as_array() {
				args := probe.as_array()
				found := r.entry(args[0].i64()) or {
					json2.Any({
						'id': json2.Any(0)
					})
				}
				assert field(found.as_map(), 'id').i64() == args[1].i64(), label
				lookups++
			}
		}
	}
	assert checks == 59 && lookups == 251
}

fn test_context_scope_safety_and_detachment() ! {
	mut entry := {
		'id':   json2.Any(1)
		'kind': json2.Any('entry')
	}
	old := context_range([json2.Any(entry)], true)!
	entry['kind'] = 'mutated'
	assert str_field((old.entry(1) or { return error('Missing entry') }).as_map(), 'kind') == 'entry'
	mut external := (old.entry(1) or { return error('Missing entry') }).as_map().clone()
	external['kind'] = 'updated'
	assert str_field((old.entry(1) or { return error('Missing entry') }).as_map(), 'kind') == 'entry'
	for bad in ['{}', '{"id":1,"kind":"duplicate"}', '{"id":2,"kind":"bad","head":3}',
		'{"id":2,"kind":"bad","edits":[{"action":"omit","target":1,"messages":[]}]}',
		'{"id":2,"kind":"bad","edits":[{"action":"replace","target":1}]}',
		'{"id":2,"kind":"bad","model":[{"role":"unknown"}]}', '{"id":2,"kind":"bad","model":{}}',
		'{"id":2,"kind":"bad","edits":"x"}',
		'{"id":2,"kind":"bad","edits":[{"action":"omit","target":-1}]}'] {
		candidate := parse_json(bad)!
		if _ := old.advance([candidate]) {
			assert false, bad
		}
		assert old.entry(2) == none
	}
}

fn test_range_works_with_compaction_after_edit_and_summarization() ! {
	input := parse_json('[
	{"kind":"entry","id":1,"model":[{"role":"user","content":"remove me"}]},
	{"kind":"entry","id":3,"model":[{"role":"user","content":"the summary source"}]},
	{"kind":"edit","id":4,"edits":[{"action":"omit","target":1}]},
	{"kind":"entry","id":7,"model":[{"role":"user","content":"retain"}]}]')!.as_array()
	before := context_range(input, true)!
	assert before.entry(2) == none
	view := before.compaction()
	cut := compaction_select_cut(view, 1) or { return error('Expected a cut') }
	assert cut == 3
	assert encode(compaction_summarized_messages(view, cut)!) == '[{"role":"user","content":"the summary source"}]'
	summary := parse_json('{"kind":"summary","id":8,"head":7,"model":[{"role":"user","content":"summary"}]}')!
	after := before.advance([summary])!
	assert after.entry(3) == none
	assert before.entry(8) == none
	assert encode(field(after.view()!, 'messages')) == '[{"role":"user","content":"summary"},{"role":"user","content":"retain"}]'
}

fn test_context_range_measurement() ! {
	if os.getenv('HASHISH_CONTEXT_RANGE_BENCH') != '1' { return }
	mut original := []json2.Any{}
	for i in 1 .. 129 {
		original << json2.Any({
			'id':    json2.Any(i)
			'kind':  json2.Any('entry')
			'model': json2.Any([json2.Any({
				'role':    json2.Any('user')
				'content': json2.Any('Review the boundary.')
			})])
		})
	}
	old := context_range(original, true)!
	edit := parse_json('{"kind":"edit","id":129,"edits":[{"action":"omit","target":31}]}')!
	mut samples := []i64{}
	for i in 0 .. 110 {
		timer := time.new_stopwatch()
		revised := old.advance([edit])!
		visible := revised.view()!
		took := timer.elapsed().nanoseconds()
		assert field(visible, 'messages').as_array().len == 127
		if i >= 10 { samples << took }
	}
	mut ordered := samples.clone()
	ordered.sort()
	println(encode(json2.Any({
		'initialEntries': json2.Any(128)
		'warmup':         10
		'samples':        100
		'p50Ns':          ordered[49]
		'p95Ns':          ordered[94]
		'p99Ns':          ordered[98]
		'ns':             json2.Any(samples.map(json2.Any(it)))
	})))
}
