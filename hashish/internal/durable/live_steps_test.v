module durable

import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import time

fn live_allow(action string, target string) bool {
	return (action in ['model', 'progress', 'thinking'] && target == 'local/billing/v1')
		|| (action == 'tool' && target == 'lookup')
}

fn test_live_rows_follow_the_pinned_transcript_and_suppress_lagging_frames() ! {
	inputs := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-provider-blocks.json').to_string())!.as_map()
	cases := field(inputs, 'cases').as_array()
	traces := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-live-steps.json').to_string())!.as_array()
	assert cases.len == 18 && cases.len == traces.len
	mut frames, mut selections, mut stable := 0, 0, 0
	for i, sample in cases {
		row := sample.as_map()
		ref := traces[i].as_map()
		assert str_field(row, 'label') == str_field(ref, 'label')
		at := field(ref, 'at').i64()
		s := open_provider_stream('local', 'billing/v1', live_allow)!
		// The UI may subscribe before the first event arrives.
		assert s.transcript(at, [])! == field(ref, 'committed')
		if _ := s.live_tool(at, 'row') { assert false }
		steps := field(row, 'steps').as_array()
		expected := field(ref, 'frames').as_array()
		assert steps.len == expected.len
		mut prior := ''
		for j, step in steps {
			s.push(field(step.as_map(), 'frame'))!
			out := s.transcript(at, [at - 1])!
			want := expected[j].as_map()
			assert render(out, .canonical) == render(field(want, 'view'), .canonical), '${i} ${j} ${encode(out)}'
			key := render(field(out.as_map(), 'before'), .canonical) + render(field(out.as_map(), 'after'), .canonical)
			assert (key == prior) == field(want, 'stable').bool()
			if key == prior { stable++ }
			prior = key
			for selected in field(want, 'calls').as_array() {
				id := str_field(selected.as_map(), 'id')
				if _ := s.live_tool(at - 1, id) {
					assert false
				}
				assert render(s.live_tool(at, id)!, .canonical) == render(selected, .canonical)
				selections++
			}
			frames++
		}
		if _ := s.transcript(at + 1, []) {
			assert false
		}
		assert s.transcript(at, [at])! == field(ref, 'committed')
		assert s.transcript(at, [])! == field(ref, 'committed')
		if _ := s.live_tool(at, 'row') {
			assert false
		}
		s.close()
		if _ := s.transcript(at, []) {
			assert false
		}
	}
	assert frames == 165 && selections == 19 && stable == 126
}

fn test_thought_status_never_echoes_a_summary_or_argument_and_steps_move_as_one() {
	mut blocks := [
		ProviderBlock{ kind: 'toolcall', id: 'one', name: 'lookup', text: 'raw arguments' },
		ProviderBlock{ kind: 'thinking', text: 'status summary' },
		ProviderBlock{ kind: 'toolcall', id: 'two', name: 'lookup' },
		ProviderBlock{ kind: 'text', text: '\u00a0\ufeff\u3000' },
		ProviderBlock{ kind: 'thinking', text: 'another summary' },
	]
	first := live_rows(blocks, 2, true)
	assert field(first, 'before').as_array().map(str_field(it.as_map(), 'id')) == [
		't:2',
		'one',
		'two',
	]
	assert field(first, 'after').as_array().len == 0
	assert !encode(first).contains('summary') && !encode(first).contains('arguments')
	blocks << ProviderBlock{ kind: 'text', text: 'Review' }
	after := live_rows(blocks, 2, true)
	assert field(after, 'before').as_array().len == 1
	assert !field(field(after, 'before').as_array()[0].as_map(), 'streaming').bool()
	assert field(after, 'after').as_array().map(str_field(it.as_map(), 'id')) == ['one', 'two']
}

fn test_live_authorization_loss_erases_the_selection() ! {
	revoke := chan bool{cap: 1}
	s := open_provider_stream('local', 'billing/v1', fn [revoke] (action string, target string) bool {
		return revoke.len == 0 && live_allow(action, target)
	})!
	s.push(parse_json('{"sequence":0,"type":"start","provider":"local","model":"billing/v1"}')!)!
	s.push(parse_json('{"sequence":1,"type":"toolcall_start","id":"one","name":"lookup","contentIndex":0}')!)!
	s.push(parse_json('{"sequence":2,"type":"toolcall_delta","delta":"{","contentIndex":0}')!)!
	if _ := s.transcript(-1, []) {
		assert false
	}
	if _ := s.transcript(9007199254740992, []) {
		assert false
	}
	if _ := s.live_tool(0, 'one') {
		assert false
	}
	s.transcript(3, [])!
	s.live_tool(3, 'one')!
	revoke <- true
	if _ := s.live_tool(3, 'one') {
		assert false
	}
	_ := <-revoke
	if _ := s.transcript(3, []) {
		assert false
	}
	if _ := s.snapshot() {
		assert false
	}
}

fn test_measure_transcript_replay() ! {
	if os.getenv('HASHISH_LIVE_BENCH') != '1' { return }
	data := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-provider-blocks.json').to_string())!.as_map()
	sample := field(data, 'cases').as_array().filter(str_field(it.as_map(), 'label') == 'thinking-tool')[0]
	steps := field(sample.as_map(), 'steps').as_array()
	mut samples := []i64{}
	for i in -10 .. 100 {
		timer := time.new_stopwatch()
		s := open_provider_stream('local', 'billing/v1', live_allow)!
		for step in steps {
			s.push(field(step.as_map(), 'frame'))!
			s.transcript(1, [])!
		}
		committed := s.transcript(1, [i64(1)])!
		s.close()
		elapsed := timer.elapsed().nanoseconds()
		assert str_field(committed.as_map(), 'text') == ''
		if i >= 0 { samples << elapsed }
	}
	println('Live rows ns ${steps.len} ${json2.encode(samples)}')
}
