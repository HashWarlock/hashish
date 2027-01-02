module roomdebug

import hashish.internal.durable
import hashish.internal.model { encode, field, parse_json, render, str_field }
import hashish.internal.roomplugins
import json2
import os
import rand

fn info_corpus() !map[string]json2.Any {
	d := parse_json($embed_file('testdata/pi-session-info.json').to_string())!.as_map()
	assert str_field(d, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return d
}

fn same_info(actual json2.Any, expected string, label string) ! {
	a := render(parse_json(encode(actual))!, .canonical)
	b := render(parse_json(expected)!, .canonical)
	if a != b {
		mut i := 0
		for i < a.len && i < b.len && a[i] == b[i] { i++ }
		from := if i < 45 { 0 } else { i - 45 }
		return error(label + ' got ' + a[from..int_min(i + 105, a.len)] + ' expected ' + b[from..int_min(i + 105, b.len)])
	}
}

fn test_pinned_steps_traces_and_conversation_detail() ! {
	d := info_corpus()!
	assert list(d, 'cases')!.len == 15
	mut summaries := []json2.Any{}
	for i, s in list(d, 'steps')! {
		row := s.as_map()
		step := step_of(parse_json(str_field(row, 'input'))!)!
		same_info(step, str_field(row, 'expected'), 'step ' + i.str())!
		summaries << step
	}
	assert summaries.len == 20
	traces := list(d, 'traces')!
	assert traces.len == 5
	for i, s in traces {
		row := s.as_map()
		mut chosen := []json2.Any{}
		for pos in list(row, 'indices')! { chosen << summaries[pos.int()] }
		same_info(trace_of(chosen)!, str_field(row, 'expected'), 'trace ' + i.str())!
	}
	prompts := list(d, 'prompts')!
	assert prompts.len == 3
	for i, s in prompts {
		row := s.as_map()
		same_info(prompt(parse_json(str_field(row, 'input'))!.as_map())!, str_field(row, 'expected'), 'prompt ' + i.str())!
	}
	println('PASS 20 step projections, five complete traces and three prompt replays')
}

fn info_permit(_ string, _ string) bool { return true }

fn info_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-session-info-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn info_store(root string, writes []json2.Any) ! {
	store := durable.open_chord_store(root, 'history', 'write', 'tester')!
	defer { store.close() }
	frame := encode({
		'expectedSequence': field(store.status()!.as_map(), 'lastSequence')
		'batches':          [json2.Any(writes)]
	})
	receipt := store.commit(frame, fn (_ int, _ i64) {})!
	assert !receipt.refused && receipt.receipts == [i64(3)]
}

fn info_seed(root string, entries []json2.Any) ! {
	first := durable.open_conversations(root, 'history', 'create', 'tester', durable.ConversationHost{ authorize: info_permit })!
	assert first.root(durable.ConversationOptions{})! == 1
	first.close()
	mut writes := []json2.Any{}
	// Pi's isolated fake entries start at ID 1. Reserve the lower range
	// for the real Durable conversation and its document IDs.
	for item in entries {
		mut value := item.as_map().clone()
		value['id'] = field(value, 'id').i64() + 100
		writes << json2.Any({
			'type':  json2.Any('entry')
			'value': value
		})
	}
	writes << json2.Any({
		'type':  json2.Any('task')
		'value': {
			'id':             json2.Any(4000)
			'conversationId': 1
			'kind':           'review'
			'background':     true
			'state':          {
				'status': json2.Any('pending')
			}
		}
	})
	info_store(root, writes)!
}

fn control(p &Pane, action string) !string {
	for key, name in p.actions {
		if name == action { return key }
	}
	return error('Missing control ' + action)
}

fn test_pinned_worker_reads_and_disclosure() ! {
	root := info_root()!
	defer { os.rmdir_all(root) or {} }
	d := info_corpus()!
	sample := parse_json(str_field(d, 'source'))!.as_map()
	view := obj(sample, 'view')!
	info_seed(root, list(view, 'entries')!)!
	session := durable.open_conversations(root, 'history', 'write', 'tester', durable.ConversationHost{ authorize: info_permit })!
	defer { session.close() }
	reader := open(session, 1)!
	seq := field(session.snapshot(1)!.as_map(), 'sequence')
	calls := list(d, 'worker')!
	assert calls.len == 9
	for call in calls {
		row := call.as_map()
		params := parse_json(str_field(row, 'params'))!.as_map()
		expected := str_field(row, 'expected')
		match str_field(row, 'method') {
			'steps' {
				before := field(params, 'before').i64()
				first := if before == 0 { i64(0) } else { before + 100 }
				page := reader.steps(first, field(params, 'limit').int())!.as_map()
				mut steps := []json2.Any{}
				for v in list(page, 'steps')! {
					mut record := v.as_map().clone()
					record['entry'] = field(record, 'entry').i64() - 100
					steps << json2.Any(record)
				}
				same_info({
					'steps': json2.Any(steps)
					'more':  field(page, 'more')
				}, expected, 'worker page')!
			}
			'entry' {
				id := field(params, 'entry').i64() + 100
				if expected == 'refused' {
					if _ := reader.entry(id) {
						assert false
					}
				} else {
					mut value := reader.entry(id)!.as_map().clone()
					value['id'] = field(value, 'id').i64() - 100
					same_info(value, expected, 'worker entry')!
				}
			}
			'conversation' {
				if expected == 'refused' {
					if _ := open(session, str_field(params, 'conversation').i64()) {
						assert false
					}
				} else {
					same_info(detail(sample)!, expected, 'conversation detail')!
					live := reader.conversation()!.as_map()
					assert str_field(field(live, 'prompt').as_map(), 'content') == 'Review'
					mut context := field(live, 'context').as_map().clone()
					ids := list(context, 'entries')!
					assert ids.len == 6
					context['entries'] = ids.map(json2.Any(it.i64() - 100))
					pi_context := field(parse_json(expected)!.as_map(), 'context')
					same_info(context, encode(pi_context), 'live Durable context')!
					assert field(live, 'docs').as_map().len == 5
				}
			}
			'inspect' {
				same_info(roomplugins.debug_record(str_field(d, 'inspection'))!, expected, 'inspection')!
				assert field(reader.inspect()!.as_map(), 'tasks').as_array().len == 1
			}
			'overview' {
				info := reader.overview()!.as_map()
				assert field(info, 'tasks').int() == 1 && field(info, 'submissions').int() == 0
				assert field(info, 'usage') is map[string]json2.Any
				assert field(parse_json(expected)!.as_map(), 'tasks').int() == reader.tasks()!.len
			}
			else {
				assert false
			}
		}
	}
	assert field(session.snapshot(1)!.as_map(), 'sequence') == seq
	assert reader.tasks()!.len == 1
	assert field(reader.trace(0, 200)!.as_map(), 'requests').as_array().len == 2
	for limit in [-1, 0, 201] {
		if _ := reader.steps(0, limit) {
			assert false
		}
	}
	if _ := reader.steps(-1, 1) {
		assert false
	}
	if _ := reader.steps(9007199254740992, 1) {
		assert false
	}
	if _ := reader.entry(0) {
		assert false
	}
	println('PASS nine worker cases with scoped Durable paging, entry lookup, detail, inspection and overview checks')
	mut page := reader.pane()
	assert page.render('')!.contains('Session Info')
	trace_key := control(page, 'trace')!
	summary := page.render(trace_key)!
	assert summary.contains('Prompt changed') && summary.contains('Model calls')
	assert !summary.contains('AQID') && !summary.contains('hmm')
	user := control(page, 'select-114')!
	assert page.render(user)!.contains('Show entry')
	show := control(page, 'show')!
	record := page.render(show)!
	assert record.contains('Hide entry') && record.contains('[image: 3 bytes]') && !record.contains('AQID')
	hide := control(page, 'hide')!
	assert !page.render(hide)!.contains('[image: 3 bytes]')
	if _ := page.render(show) {
		assert false
	}
	task_key := control(page, 'tasks')!
	assert page.render(task_key)!.contains('review')
	page.close()
	if _ := page.render('') {
		assert false
	}
	assert field(session.snapshot(1)!.as_map(), 'sequence') == seq
	println('PASS V pane with model calls, prompt marker, image omission, one-use Show, task and close')
}

fn test_page_timing_and_malformed_records() ! {
	mut clock := Refresh{}
	assert !clock.due(0, false)
	clock.notify(10)!
	clock.notify(500)!
	assert !clock.due(610, false)
	assert clock.due(710, true)
	assert !clock.due(1099, false)
	assert clock.due(1100, false) && !clock.due(1101, false)
	assert !clock.due(-1, true)
	assert input_title('<sender name="A &lt;B&gt; &amp; &quot;C&quot;"/> hi') == 'A <B> & "C": hi'
	assert input_title('<sender name="invalid"> hi') == '<sender name="invalid"> hi'
	assert cut('a'.repeat(158) + '💡z', 160) == 'a'.repeat(158) + '…'
	assert cut('a'.repeat(158) + '💡', 160) == 'a'.repeat(158) + '💡'
	for msg in ['{"role":"bad","timestamp":0,"content":[]}',
		'{"role":"assistant","content":[],"timestamp":9007199254740991,"durationMs":1}',
		'{"role":"toolResult","content":[],"timestamp":1,"durationMs":-1}'] {
		if _ := step_message(parse_json(msg)!.as_map()) {
			assert false
		}
	}
	println('PASS refresh coalescing, Unicode limits and malformed clocks')
}
