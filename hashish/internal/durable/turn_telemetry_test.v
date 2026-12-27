module durable

import hashish.internal.model { encode, field, parse_json, render, str_field }
import hashish.internal.telemetry
import json2
import os
import rand
import time

fn observed_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-observe-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn observed_host() TurnHost {
	return TurnHost{
		model:     'private-model'
		version:   1
		telemetry: true
		authorize: fn (_ string, _ string) bool { return true }
		generate:  fn (_ json2.Any) !json2.Any {
			return {
				'answer': json2.Any('private-answer')
			}
		}
	}
}

fn observed_rows(row json2.Any, key string) []json2.Any {
	return field(row.as_map(), key).as_array()
}

fn observed_attr(row json2.Any, key string) json2.Any {
	return field(field(row.as_map(), 'attributes').as_map(), key)
}

fn checked_batch(s TurnSession) !json2.Any {
	batch := s.take_telemetry(true)!
	telemetry.validate_worker_batch(batch)!
	assert !encode(batch).contains('private-')
	for _, count in s.telemetry_stats()!.as_map() {
		assert count.i64() == 0
	}
	return batch
}

fn check_observed_spans(spans []json2.Any, expected []json2.Any) {
	ids := spans.map(str_field(it.as_map(), 'id'))
	assert spans.len == expected.len
	for i, row in spans {
		actual := row.as_map()
		assert turn_trace_id(ids[i])
		assert ids.index(ids[i]) == i
		origin := ids.index(str_field(actual, 'parentId'))
		assert str_field(actual, 'traceId') == ids[if origin == -1 { i } else { origin }]
		mut events := []json2.Any{}
		elapsed := field(actual, 'endedMs').f64() - field(actual, 'startedMs').f64()
		assert elapsed >= 0
		mut last := f64(0)
		for event in observed_rows(row, 'events') {
			mut attributes := event.as_map().clone()
			stamp := field(attributes, 'timeMs').f64()
			assert stamp >= last && stamp <= elapsed + 0.002
			last = stamp
			attributes.delete('timeMs')
			events << json2.Any(attributes)
		}
		mut links := []json2.Any{}
		for link in observed_rows(row, 'links') {
			links << json2.Any(ids.index(str_field(link.as_map(), 'spanId')))
		}
		clean := json2.Any({
			'name':       field(actual, 'name')
			'attributes': field(actual, 'attributes')
			'parent':     origin
			'links':      links
			'status':     field(field(actual, 'status').as_map(), 'status')
			'events':     events
		})
		assert render(clean, .canonical) == render(expected[i], .canonical)
	}
}

fn observed_label(row json2.Any) string {
	value := row.as_map()
	return str_field(value, 'kind') + '/' + str_field(value, 'name') + '/' +
		str_field(value, 'unit') + '/' + render(field(value, 'attributes'), .canonical)
}

fn check_observed_metrics(metrics []json2.Any, expected []json2.Any) {
	mut counts := map[string]int{}
	mut totals := map[string]int{}
	for row in expected {
		key := observed_label(row)
		counts[key]++
		if 'value' in row.as_map() { totals[key] += field(row.as_map(), 'value').int() }
	}
	for row in metrics {
		key := observed_label(row)
		assert key in counts
		assert !key.contains('.id')
		counts[key] -= field(row.as_map(), 'count').int()
		if str_field(row.as_map(), 'kind') == 'histogram' {
			assert field(row.as_map(), 'min').f64() >= 0 && str_field(row.as_map(), 'unit') == 'ms'
		} else {
			totals[key] -= int(field(row.as_map(), 'sum').f64())
		}
	}
	for key, count in counts {
		assert count == 0, key
	}
	for key, total in totals {
		assert total == 0, key
	}
}

fn test_observe_commits_reopen_and_abort_against_pi() ! {
	reference := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-turn-telemetry.json').to_string())!
	assert str_field(reference.as_map(), 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	root := observed_root()!
	defer { os.rmdir_all(root) or {} }
	calls := chan string{cap: 8}
	host := TurnHost{
		...observed_host()
		generate:    fn (input json2.Any) !json2.Any {
			if field(input.as_map(), 'runId').i64() == 17 { return error('private-diagnostic') }
			if observed_rows(input, 'messages').len == 1 {
				return parse_json('{"calls":[{"id":"private-id","name":"review","arguments":{"text":"private-argument"}}]}')!
			}
			return {
				'answer': json2.Any('private-answer')
			}
		}
		after_tools: fn (input json2.Any) !json2.Any {
			assert encode(input).contains('private-result')
			return json2.null
		}
		finish_hook: fn (_ json2.Any) !bool { return false }
	}
	tools := [TurnTool{
		name:        'review'
		version:     1
		replay_safe: true
		accept:      fn (args json2.Any) bool {
			return str_field(args.as_map(), 'text') == 'private-argument'
		}
		execute:     fn [calls] (id string, _ json2.Any) !json2.Any {
			calls <- id
			return {
				'text': json2.Any('private-result')
			}
		}
	}]
	s := open_turn_session(root, 'trace', 'create', 'demo', host, tools)!
	receipt := s.submit('private-request', 'private-input', 'reject')!
	assert !encode(receipt).contains('turn-')
	assert encode(s.submit('private-request', 'private-input', 'reject')!) == encode(receipt)
	s.step()!
	s.step()!
	s.close()
	first := checked_batch(s)!
	mut spans := observed_rows(first, 'spans').clone()
	mut metrics := observed_rows(first, 'metrics').clone()
	assert spans.len == 3
	trace := str_field(spans[0].as_map(), 'id')
	w := open_turn_session(root, 'trace', 'write', 'demo', host, tools)!
	assert field(w.telemetry_stats()!.as_map(), 'queuedSpans').int() == 0
	w.step()!
	w.step()!
	assert calls.len == 1
	invoked := <-calls
	assert invoked == 'private-id'
	assert !encode(w.view()!).contains(trace)
	assert !encode(w.answer('private-request')!).contains(trace)
	w.submit_linked('private-next', 'private-input', 'reject', trace)!
	w.abort_turn(13)!
	w.submit('private-fault', 'private-input', 'reject')!
	if _ := w.step() {
		assert false
	}
	w.close()
	second := checked_batch(w)!
	spans << observed_rows(second, 'spans')
	metrics << observed_rows(second, 'metrics')
	check_observed_spans(spans, observed_rows(reference, 'spans'))
	check_observed_metrics(metrics, observed_rows(reference, 'metrics'))
	assert observed_rows(checked_batch(w)!, 'spans').len == 0
}

fn test_observe_refused_storage_emits_no_provisional_writes() ! {
	root := observed_root()!
	defer { os.rmdir_all(root) or {} }
	s := open_turn_session(root, 'failed', 'create', 'demo', observed_host(), [])!
	s.submit('one', 'private-input', 'reject')!
	other := open_chord_store(root, 'failed', 'write', 'demo')!
	other.exchange('{"op":"commit","expectedSequence":3,"batches":[[{"type":"conversation","value":{"id":99}}]]}')!
	other.close()
	if _ := s.step() {
		assert false
	}
	s.close()
	batch := checked_batch(s)!
	spans := observed_rows(batch, 'spans')
	assert spans.len == 2
	assert observed_attr(spans[1], 'outcome').str() == 'faulted'
	events := observed_rows(spans[1], 'events')
	assert events.len == 1 && observed_attr(events[0], 'type').str() == 'storage_failed'
	assert !encode(batch).contains('pi.assistant')
	assert encode(batch).contains('pi.durable.reports')
}

fn test_observe_queued_inputs_keep_their_own_roots() ! {
	root := observed_root()!
	defer { os.rmdir_all(root) or {} }
	host := TurnHost{ ...observed_host(), follow_up: 'all' }
	s := open_turn_session(root, 'group', 'create', 'demo', host, [])!
	s.submit('one', 'private-input', 'reject')!
	s.submit('two', 'private-next', 'followUp')!
	s.submit('three', 'private-tail', 'followUp')!
	s.step()!
	s.step()!
	s.close()
	batch := checked_batch(s)!
	spans := observed_rows(batch, 'spans')
	assert spans.len == 5
	assert observed_attr(spans[1], 'result').str() == 'queued'
	assert observed_attr(spans[2], 'result').str() == 'queued'
	assert str_field(spans[4].as_map(), 'parentId') == str_field(spans[1].as_map(), 'id')
	links := observed_rows(spans[4], 'links')
	assert links.len == 1 && str_field(links[0].as_map(), 'spanId') == str_field(spans[2].as_map(), 'id')
	mut total := 0
	mut count := 0
	for row in observed_rows(batch, 'metrics') {
		if str_field(row.as_map(), 'name') != 'pi.durable.tasks.active' { continue }
		total += int(field(row.as_map(), 'sum').f64())
		count += field(row.as_map(), 'count').int()
	}
	assert total == 0 && count == 4
}

fn test_observe_notes_and_continuation_exclude_text_and_preserve_roots() ! {
	root := observed_root()!
	defer { os.rmdir_all(root) or {} }
	host := TurnHost{
		...observed_host()
		generate: fn (input json2.Any) !json2.Any {
			assert !encode(input).contains('private-note')
			assert !encode(input).contains('turn-')
			return {
				'answer': json2.Any('private-answer')
			}
		}
	}
	s := open_turn_session(root, 'notes', 'create', 'demo', host, [])!
	if _ := s.continue_turn('empty', '') {
		assert false
	}
	s.submit('one', 'private-input', 'reject')!
	if _ := s.continue_turn('busy', '') {
		assert false
	}
	initial := checked_batch(s)!
	assert observed_rows(initial, 'spans').len == 2
	denied := observed_rows(initial, 'spans')[1]
	assert str_field(field(denied.as_map(), 'status').as_map(), 'status') == 'error'
	assert observed_rows(denied, 'events').len == 0
	id := str_field(observed_rows(initial, 'spans')[0].as_map(), 'id')
	for invalid in ['private-request', id + 'x', id[..42] + '01', id[..42] + '9007199254740992'] {
		if _ := s.write_note('note', 'private-note', invalid) {
			assert false
		}
	}
	note := s.write_note('note', 'private-note', id)!
	assert str_field(note.as_map(), 'status') == 'done'
	if _ := s.submit('note', 'private-note', 'reject') {
		assert false
	}
	s.step()!
	s.continue_turn('again', id)!
	s.close()
	batch := checked_batch(s)!
	spans := observed_rows(batch, 'spans')
	assert spans.len == 3
	assert str_field(spans[0].as_map(), 'parentId') == id
	assert observed_attr(spans[0], 'submission.type').str() == 'write'
	assert observed_attr(spans[0], 'result').str() == 'done'
	assert observed_rows(spans[0], 'events').map(str_field(it.as_map(), 'name')) == [
		'pi.durable.entry',
		'pi.durable.submission',
	]
	assert 'parentId' !in spans[2].as_map()
	assert observed_attr(spans[2], 'submission.type').str() == 'continue'
	assert str_field(observed_rows(spans[2], 'links')[0].as_map(), 'spanId') == id
	w := open_turn_session(root, 'notes', 'write', 'demo', host, [])!
	assert w.note('note')! == 'private-note'
	assert encode(w.write_note('note', 'private-note', id)!) == encode(note)
	w.step()!
	assert encode(w.answer('again')!).contains('private-answer')
	w.close()
	last := checked_batch(w)!
	restored := observed_rows(last, 'spans')
	assert restored.len == 1
	assert observed_attr(restored[0], 'resumed').bool()
	assert str_field(restored[0].as_map(), 'parentId') == str_field(spans[2].as_map(), 'id')
	reference := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-turn-telemetry.json').to_string())!
	notes := field(reference.as_map(), 'notes')
	mut samples := []json2.Any{}
	mut all_spans := []json2.Any{}
	for part in [initial, batch, last] {
		samples << observed_rows(part, 'metrics')
		all_spans << observed_rows(part, 'spans')
	}
	check_observed_spans(all_spans, observed_rows(notes, 'spans'))
	check_observed_metrics(samples, observed_rows(notes, 'metrics'))
}

fn test_observe_disabled_legacy_and_revoked_drain() ! {
	root := observed_root()!
	defer { os.rmdir_all(root) or {} }
	legacy := TurnHost{ ...observed_host(), telemetry: false }
	s := open_turn_session(root, 'access', 'create', 'demo', legacy, [])!
	s.submit('one', 'private-input', 'reject')!
	s.close()
	if _ := s.take_telemetry(true) {
		assert false
	}
	deny := chan bool{cap: 1}
	host := TurnHost{
		...observed_host()
		authorize: fn [deny] (action string, target string) bool {
			if action == 'telemetry' { return target == 'read' && deny.len == 0 }
			return action == 'model'
		}
	}
	w := open_turn_session(root, 'access', 'write', 'demo', host, [])!
	if _ := w.write_note('denied', 'private-note', '') {
		assert false
	}
	w.step()!
	w.close()
	deny <- true
	if _ := w.take_telemetry(true) {
		assert false
	}
	if _ := w.telemetry_stats() {
		assert false
	}
	_ = <-deny
	spans := observed_rows(checked_batch(w)!, 'spans')
	assert spans.len == 1 && 'parentId' !in spans[0].as_map()
	assert observed_attr(spans[0], 'resumed').bool()
}

fn observed_dispatch(s TurnSession, finished chan bool) {
	s.step() or {
		finished <- false
		return
	}
	finished <- true
}

fn observed_wait(ch chan bool) !bool {
	select {
		value := <-ch {
			return value
		}
		10 * time.second {
			return error('Turn callback timeout')
		}
	}
	return error('Interrupted')
}

fn test_observe_interrupt_and_explicit_abort_are_distinct() ! {
	root := observed_root()!
	defer { os.rmdir_all(root) or {} }
	started := chan bool{cap: 1}
	resume := chan bool{cap: 1}
	finished := chan bool{cap: 1}
	host := TurnHost{
		...observed_host()
		generate: fn [started, resume] (_ json2.Any) !json2.Any {
			started <- true
			observed_wait(resume)!
			return error('private-error-after-cancel')
		}
	}
	s := open_turn_session(root, 'late', 'create', 'demo', host, [])!
	s.submit('one', 'private-input', 'reject')!
	spawn observed_dispatch(s, finished)
	observed_wait(started)!
	s.submit('steer', 'private-steer', 'steer')!
	s.abort_turn(3)!
	resume <- true
	done := observed_wait(finished)!
	assert !done
	s.close()
	batch := checked_batch(s)!
	spans := observed_rows(batch, 'spans')
	assert spans.len == 4
	id := str_field(spans[0].as_map(), 'id')
	assert str_field(observed_rows(spans[1], 'links')[0].as_map(), 'spanId') == id
	assert observed_attr(spans[2], 'kind').str() == 'abort'
	assert observed_attr(spans[3], 'kind').str() == 'run'
	assert observed_rows(spans[2], 'events').len == 2 && observed_rows(spans[3], 'events').len == 0
	for row in spans[2..] {
		assert observed_attr(row, 'outcome').str() == 'aborted'
		assert str_field(field(row.as_map(), 'status').as_map(), 'status') == 'ok'
		assert str_field(row.as_map(), 'parentId') == id
	}
	assert !encode(batch).contains('pi.durable.report')
}

fn test_observe_loss_does_not_retry_a_committed_turn() ! {
	root := observed_root()!
	defer { os.rmdir_all(root) or {} }
	s := open_turn_session(root, 'limited', 'create', 'demo', observed_host(), [])!
	mut runner := s.owner
	runner.signals.recorder = telemetry.ingest_recorder(1)!
	s.submit('one', 'private-input', 'reject')!
	s.step()!
	s.step()!
	assert encode(s.answer('one')!).contains('private-answer')
	s.close()
	stats := s.telemetry_stats()!.as_map()
	assert field(stats, 'droppedSpans').i64() == 1
	assert field(stats, 'droppedMetrics').i64() >= 1
	assert observed_rows(s.take_telemetry(true)!, 'spans').len == 1
}

fn test_observe_recovery_latency() ! {
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{}
	for i in 0 .. (if measuring { 110 } else { 1 }) {
		root := observed_root()!
		host := observed_host()
		timer := time.new_stopwatch()
		s := open_turn_session(root, 'bench', 'create', 'demo', host, [])!
		s.submit('one', 'private-input', 'reject')!
		s.close()
		first := s.take_telemetry(true)!
		w := open_turn_session(root, 'bench', 'write', 'demo', host, [])!
		w.step()!
		w.close()
		second := w.take_telemetry(true)!
		elapsed := timer.elapsed().nanoseconds()
		os.rmdir_all(root)!
		assert observed_rows(first, 'spans').len == 1
		spans := observed_rows(second, 'spans')
		assert spans.len == 1 && observed_attr(spans[0], 'resumed').bool()
		mut count := 0
		for batch in [first, second] {
			telemetry.validate_worker_batch(batch)!
			for row in observed_rows(batch, 'metrics') {
				count += field(row.as_map(), 'count').int()
			}
		}
		assert count == 5
		if i >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(encode({
		'reopens':      json2.Any(1)
		'spans':        2
		'measurements': 5
		'warmup':       10
		'samples':      samples.len
		'p50Ns':        sorted[49]
		'p95Ns':        sorted[94]
		'p99Ns':        sorted[98]
		'ns':           json2.Any(samples.map(json2.Any(it)))
	}))
}

fn test_observe_summary_recovery_reports_and_standalone_failure() ! {
	root := observed_root()!
	defer { os.rmdir_all(root) or {} }
	reports := chan string{cap: 2}
	cfg := TurnCompaction{
		provider:   'ext.model-test'
		model_id:   'demo'
		version:    1
		keep:       1
		reserve:    30
		background: 70
		report:     fn [reports] (name string) { reports <- name }
		invoke:     fn (_ string) !string { return error('unexpected dispatch') }
		before:     [
			TurnSummaryHook{
				name:    'private-hook'
				version: 1
				decide:  fn (_ json2.Any) !json2.Any {
					return error('private-exception')
				}
			},
			TurnSummaryHook{
				name:    'replace'
				version: 1
				decide:  fn (_ json2.Any) !json2.Any {
					return {
						'kind':    json2.Any('summary')
						'summary': 'private-summary'
					}
				}
			},
		]
	}
	host := TurnHost{ ...observed_host(), compaction: cfg }
	s := open_turn_session(root, 'compact', 'create', 'demo', host, [])!
	s.submit('one', 'private-input', 'reject')!
	s.step()!
	s.submit('two', 'private-next', 'reject')!
	s.request_summary(rand.uuid_v4(), 'private-focus')!
	s.close()
	old := observed_rows(checked_batch(s)!, 'spans')
	w := open_turn_session(root, 'compact', 'write', 'demo', host, [])!
	w.step_summary()!
	w.step()!
	assert reports.len == 1
	w.close()
	batch := checked_batch(w)!
	spans := observed_rows(batch, 'spans')
	assert spans.len == 2
	for span in spans {
		assert observed_attr(span, 'resumed').bool()
		assert str_field(span.as_map(), 'parentId') == str_field(old.last().as_map(), 'id')
	}
	assert observed_attr(spans[0], 'task.name').str() == 'pi.compaction'
	assert observed_attr(spans[0], 'outcome').str() == 'waiting'
	assert observed_attr(observed_rows(spans[0], 'events')[0], 'type').str() == 'extension_error'
	assert encode(spans[1]).contains('pi.compaction')
	assert encode(batch).contains('pi.durable.reports')
	// A direct reset has no admission or task span. A refused write
	// still counts as one failed storage operation.
	u := open_turn_session(root, 'failed', 'create', 'demo', host, [])!
	other := open_chord_store(root, 'failed', 'write', 'demo')!
	other.exchange('{"op":"commit","expectedSequence":2,"batches":[[{"type":"conversation","value":{"id":99}}]]}')!
	other.close()
	if _ := u.reset_context('private-reset') {
		assert false
	}
	u.close()
	failed := checked_batch(u)!
	assert observed_rows(failed, 'spans').len == 0
	metrics := observed_rows(failed, 'metrics')
	assert metrics.len == 1 && observed_attr(metrics[0], 'type').str() == 'storage_failed'
	assert field(metrics[0].as_map(), 'sum').f64() == 1
}
