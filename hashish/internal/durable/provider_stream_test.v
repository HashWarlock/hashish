module durable

import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import rand
import time

fn provider_allow(action string, target string) bool {
	return (action in ['model', 'thinking', 'progress'] && target == 'local/billing/v1')
		|| (action == 'tool' && target == 'lookup')
}

fn provider_fixture() ![]json2.Any {
	suite := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-provider-blocks.json').to_string())!.as_map()
	assert str_field(suite, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return field(suite, 'cases').as_array()
}

fn provider_case(cases []json2.Any, label string) ![]json2.Any {
	for row in cases {
		if str_field(row.as_map(), 'label') == label {
			return field(row.as_map(), 'steps').as_array()
		}
	}
	return error('Missing provider case')
}

fn provider_replay(s ProviderStream, steps []json2.Any) ! {
	for step in steps {
		s.push(field(step.as_map(), 'frame'))!
	}
}

fn test_provider_compares_every_block_to_pi() ! {
	cases := provider_fixture()!
	assert cases.len == 18
	mut frames := 0
	for item in cases {
		row := item.as_map()
		s := open_provider_stream('local', 'billing/v1', provider_allow)!
		if _ := s.snapshot() {
			assert false
		}
		steps := field(row, 'steps').as_array()
		for i, step in steps {
			frame := field(step.as_map(), 'frame')
			s.push(frame) or { return error(str_field(row, 'label') + ' step ' + i.str() + ' refused') }
			frames++
			saved := s.snapshot()!.as_map()
			assert str_field(saved, 'role') == 'assistant'
			assert str_field(saved, 'provider') == 'local'
			assert str_field(saved, 'model') == 'billing/v1'
			reason := if 'reason' in frame.as_map() {
				str_field(frame.as_map(), 'reason')
			} else {
				'pending'
			}
			assert str_field(saved, 'stopReason') == reason
			expected := render(field(step.as_map(), 'content'), .canonical)
			assert render(field(saved, 'content'), .canonical) == expected, str_field(row, 'label') + ' step ' + i.str()
			if i == steps.len - 1 && 'answer' in row {
				assert str_field(s.answer()!.as_map(), 'answer') == str_field(row, 'answer')
			} else {
				if _ := s.answer() {
					assert false
				}
			}
		}
		copy := s
		terminal := s.snapshot()!
		if _ := copy.push(field(steps.last().as_map(), 'frame')) {
			assert false
		}
		store_same(terminal, s.snapshot()!)!
		s.close()
		if _ := copy.snapshot() {
			assert false
		}
		if _ := copy.answer() {
			assert false
		}
	}
	assert frames == 165
}

fn refused_provider(steps []json2.Any, bad json2.Any) ! {
	s := open_provider_stream('local', 'billing/v1', provider_allow)!
	defer { s.close() }
	provider_replay(s, steps)!
	if _ := s.push(bad) {
		assert false, encode(bad)
	} else {
		assert err.msg() == stream_invalid
	}
	if _ := s.snapshot() {
		assert false
	}
	if _ := s.answer() {
		assert false
	}
	if _ := s.push(parse_json('{"sequence":0,"type":"start","provider":"local","model":"billing/v1"}')!) {
		assert false
	}
}

fn test_provider_refuses_wrong_order_identity_and_mismatched_end() ! {
	cases := provider_fixture()!
	steps := provider_case(cases, 'thinking-same')!
	for bad in [
		'{"sequence":0,"type":"done","reason":"stop"}',
		'{"sequence":0,"type":"start","provider":"other","model":"billing/v1"}',
		'{"sequence":0,"type":"start","provider":"local","model":"wrong"}',
		'{"sequence":4294967296,"type":"start","provider":"local","model":"billing/v1"}',
		'{"sequence":0,"type":"text_start","contentIndex":0}',
	] {
		refused_provider([], parse_json(bad)!)!
	}
	for bad in [
		'{"sequence":3,"type":"text_delta","contentIndex":0,"delta":"a"}',
		'{"sequence":3,"type":"text_delta","contentIndex":2,"delta":"a"}',
		'{"sequence":3,"type":"text_delta","contentIndex":-1,"delta":"a"}',
		'{"sequence":3,"type":"text_start","contentIndex":1}',
		'{"sequence":3,"type":"text_start","contentIndex":3}',
		'{"sequence":3,"type":"thinking_delta","contentIndex":0,"delta":1}',
		'{"sequence":3,"type":"text_delta","contentIndex":1,"delta":"Bearer secret"}',
		'{"sequence":3,"type":"toolcall_start","contentIndex":2,"id":"i","name":"denied"}',
		'{"sequence":4,"type":"text_delta","contentIndex":1,"delta":"a"}',
		'{"sequence":2,"type":"text_delta","contentIndex":1,"delta":"a"}',
		'{"sequence":3,"type":"text_start","contentIndex":4294967298}',
	] {
		refused_provider(steps[..3], parse_json(bad)!)!
	}
	last := field(steps.last().as_map(), 'frame')
	mut early := last.as_map().clone()
	early['sequence'] = 3
	refused_provider(steps[..3], early)!
	prefix := steps[..steps.len - 1]
	for change in ['Ship!', 'different'] {
		refused_provider(prefix, parse_json(encode(last).replace('Ship?', change))!)!
	}
	refused_provider(prefix, parse_json(encode(last).replace('billing/v1', 'other'))!)!
	refused_provider(prefix, parse_json(encode(last).replace('"stop"', '"toolUse"'))!)!
	refused_provider(prefix, {
		'sequence':     json2.Any(prefix.len)
		'type':         'text_delta'
		'contentIndex': 1
		'delta':        'late'
	})!
	refused_provider(steps[..3], {
		'sequence':     json2.Any(3)
		'type':         'text_delta'
		'contentIndex': 1
		'delta':        'a'.repeat(16385)
	})!
	redacted := provider_case(cases, 'redacted')!
	refused_provider(redacted[..2], parse_json('{"sequence":2,"type":"thinking_delta","contentIndex":0,"delta":"a"}')!)!
	refused_provider(redacted[..2], parse_json('{"sequence":2,"type":"thinking_end","contentIndex":0,"content":"a"}')!)!
}

fn test_provider_tool_progress_cannot_become_a_call_and_permissions_are_live() ! {
	cases := provider_fixture()!
	steps := provider_case(cases, 'thinking-tool')!
	for bad in [
		'{"type":"toolcall_delta","sequence":8,"contentIndex":2,"delta":"[]"}',
		'{"type":"toolcall_delta","sequence":8,"contentIndex":2,"delta":"{\\"token\\":\\"abc\\"}"}',
		'{"type":"toolcall_start","sequence":8,"contentIndex":3,"id":"row","name":"lookup"}',
	] {
		refused_provider(steps[..8], parse_json(bad)!)!
	}
	mut early := field(steps[13].as_map(), 'frame').as_map().clone()
	early['sequence'] = 9
	refused_provider(steps[..9], early)!
	finish := encode(field(steps[13].as_map(), 'frame'))
	for change in [finish.replace('A1', 'A2'), finish.replace('lookup', 'other'),
		finish.replace('row', 'wrong')] {
		refused_provider(steps[..13], parse_json(change)!)!
	}
	for denied in ['thinking', 'model', 'progress', 'tool'] {
		revoked := chan bool{cap: 1}
		s := open_provider_stream('local', 'billing/v1', fn [revoked, denied] (action string, target string) bool {
			return provider_allow(action, target) && !(revoked.len > 0 && action == denied)
		})!
		provider_replay(s, steps[..9])!
		revoked <- true
		if _ := s.snapshot() {
			assert false
		}
		_ := <-revoked
		if _ := s.snapshot() {
			assert false
		}
		if _ := s.push(field(steps[9].as_map(), 'frame')) {
			assert false
		}
		s.close()
	}
}

fn test_provider_only_answer_reaches_persisted_private_turn() ! {
	root := os.join_path(os.temp_dir(), 'vroom-provider-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	steps := provider_case(provider_fixture()!, 'thinking-replace')!
	host := TurnHost{
		model:     'billing'
		version:   1
		authorize: fn (action string, target string) bool {
			return action == 'model' && target == 'billing'
		}
		generate:  fn [steps] (_ json2.Any) !json2.Any {
			stream := open_provider_stream('local', 'billing/v1', provider_allow)!
			defer { stream.close() }
			provider_replay(stream, steps)!
			return stream.answer()!
		}
	}
	s := open_turn_session(root, 'product', 'create', 'demo', host, [])!
	defer { s.close() }
	s.submit('request', 'Review', 'reject')!
	s.step()!
	s.close()
	reopened := open_turn_session(root, 'product', 'write', 'demo', host, [])!
	defer { reopened.close() }
	entry := reopened.answer('request')!
	content := field(field(entry.as_map(), 'model').as_array()[0].as_map(), 'content')
	assert render(content, .canonical) == '[{"text":"Hold! April","type":"text"}]'
	assert !encode(reopened.view()!).contains('🚀')
	assert !encode(entry).contains('Ship?')
}

fn test_provider_bounds_on_events_blocks_and_bytes() ! {
	cases := provider_fixture()!
	first := provider_case(cases, 'thinking-same')!
	for limit in ['frames', 'blocks', 'bytes'] {
		s := open_provider_stream('local', 'billing/v1', provider_allow)!
		defer { s.close() }
		s.push(field(first[0].as_map(), 'frame'))!
		total := if limit == 'blocks' {
			32
		} else if limit == 'bytes' {
			3
		} else {
			1
		}
		for i in 0 .. total {
			s.push({
				'type':         json2.Any('text_start')
				'contentIndex': i
				'sequence':     i + 1
			})!
		}
		match limit {
			'blocks' {
				if _ := s.push({
					'type':         json2.Any('text_start')
					'contentIndex': 32
					'sequence':     33
				}) {
					assert false
				}
			}
			'bytes' {
				for i in 0 .. 2 {
					s.push({
						'type':         json2.Any('text_delta')
						'contentIndex': i
						'sequence':     i + 4
						'delta':        'a'.repeat(16384)
					})!
				}
				if _ := s.push({
					'type':         json2.Any('text_delta')
					'contentIndex': 2
					'sequence':     6
					'delta':        'x'
				}) {
					assert false
				}
			}
			else {
				for i in 2 .. 4096 {
					s.push({
						'type':         json2.Any('text_delta')
						'contentIndex': 0
						'sequence':     i
						'delta':        ''
					})!
				}
				if _ := s.push({
					'type':         json2.Any('text_end')
					'contentIndex': 0
					'sequence':     4096
					'content':      ''
				}) {
					assert false
				}
			}
		}
		if _ := s.snapshot() {
			assert false
		}
	}
}

fn test_provider_interleaved_snapshot_latency() ! {
	cases := provider_fixture()!
	steps := provider_case(cases, 'thinking-tool')!
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{}
	for i in 0 .. (if measuring { 110 } else { 1 }) {
		timer := time.new_stopwatch()
		s := open_provider_stream('local', 'billing/v1', provider_allow)!
		mut final := json2.Any(json2.null)
		for step in steps {
			s.push(field(step.as_map(), 'frame'))!
			final = s.snapshot()!
		}
		s.close()
		elapsed := timer.elapsed().nanoseconds()
		assert str_field(final.as_map(), 'stopReason') == 'toolUse'
		assert field(final.as_map(), 'content').as_array().len == 3
		if i >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(encode({
		'frames':    json2.Any(steps.len)
		'blocks':    3
		'snapshots': steps.len
		'warmup':    10
		'samples':   samples.len
		'p50Ns':     sorted[49]
		'p95Ns':     sorted[94]
		'p99Ns':     sorted[98]
		'ns':        json2.Any(samples.map(json2.Any(it)))
	}))
}
