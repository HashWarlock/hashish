module telemetry

import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import time

fn sender_span(i int) json2.Any {
	id := 'browser:p:' + i.str()
	return {
		'id':         json2.Any(id)
		'traceId':    id
		'name':       'work'
		'startedMs':  1
		'endedMs':    2
		'attributes': map[string]json2.Any{}
		'events':     []json2.Any{}
		'links':      []json2.Any{}
		'status':     {
			'status': json2.Any('ok')
		}
	}
}

fn sender_metric(i int, interval int, count int) json2.Any {
	return {
		'name':       json2.Any('hits.' + i.str())
		'intervalMs': interval
		'kind':       'counter'
		'attributes': map[string]json2.Any{}
		'count':      count
		'sum':        count
		'min':        1
		'max':        1
	}
}

fn sender_input(first int, spans int, metrics_count int, interval int) json2.Any {
	mut events := []json2.Any{}
	mut rows := []json2.Any{}
	for i in 0 .. spans { events << sender_span(first + i) }
	for i in 0 .. metrics_count { rows << sender_metric(first + i, interval, 1) }
	return {
		'spans':   json2.Any(events)
		'metrics': rows
	}
}

// Expand consecutive ids from the pinned fixture. Check every row in order
// as well as its full contents, including merged counts and interval times.
fn check_sender_batch(batch json2.Any, recipe json2.Any) {
	actual := batch.as_map()
	expected := recipe.as_map()
	assert actual.len == expected.len
	for field_name, groups in expected {
		assert field_name in actual
		rows := field(actual, field_name).as_array()
		mut index := 0
		for range in groups.as_array() {
			run := range.as_array()
			for i in 0 .. run[1].int() {
				assert index < rows.len
				id := run[0].int() + i
				row := if field_name == 'spans' {
					sender_span(id)
				} else {
					sender_metric(id, run[2].int(), run[3].int())
				}
				assert render(rows[index], .canonical) == render(row, .canonical)
				index++
			}
		}
		assert rows.len == index
	}
}

fn test_chord_sender_against_pinned_calls() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/telemetry/testdata/pi-ingest-sender.json').to_string()
	result := parse_json(raw)!.as_map()
	assert str_field(result, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	limits := field(result, 'limits').as_map()
	assert field(limits, 'PAGE_BATCH_SPANS').int() == page_batch_spans
	assert field(limits, 'WORKER_BATCH_ROWS').int() == worker_batch_rows
	traces := field(result, 'traces').as_array()
	mut steps, mut calls := 0, 0
	for sample in traces {
		trace := sample.as_map()
		mut recorder := ingest_recorder(field(trace, 'capacity').int())!
		mut sender := recorder.sender(if str_field(trace, 'role') == 'page' {
			IngestDestination.page
		} else {
			IngestDestination.worker
		})!
		mut now := i64(0)
		mut active := u64(0)
		mut releases := 0
		mut live := false
		for frame in field(trace, 'frames').as_array() {
			item := frame.as_map()
			action := field(item, 'action').as_map()
			op := str_field(action, 'op')
			match op {
				'add' {
					recorder.ingest(sender_input(field(action, 'first').int(), field(action, 'spans').int(),
						field(action, 'metrics').int(), field(action, 'interval').int()))!
				}
				'time' { now = field(action, 'ms').i64() }
				'bind' { live = str_field(action, 'state') == 'live' }
				'send' {
					for partial in field(action, 'partial').as_array() {
						queued := sender.send(partial.bool())!
						assert queued == (releases == 0)
					}
				}
				'complete' {
					assert active != 0
					sender.settle(active, str_field(action, 'result') != 'loss')!
					active = 0
				}
				'stop' {}
				'recorderStop' { recorder.stop(field(action, 'discard').bool()) }
				else {
					assert false, op
				}
			}
			if op == 'stop' || field(action, 'stop').bool() {
				assert sender.stop().kind == .release
				live = false
				releases++
			}
			mut delivered := false
			for {
				next := sender.dispatch(now, live)!
				if next.kind == .deliver {
					assert active == 0 && live && next.ticket != 0
					assert !delivered && 'output' in item
					check_sender_batch(next.batch, field(item, 'output'))
					active = next.ticket
					delivered = true
					calls++
					continue
				}
				assert next.ticket == 0 && next.batch is json2.Null
				if next.kind == .empty || next.kind == .requeued { continue }
				assert next.kind in [.busy, .idle]
				assert (next.kind == .busy) == (active != 0)
				break
			}
			assert delivered == ('output' in item)
			ss := sender.stats()
			rs := recorder.stats()
			assert ss.sending == field(item, 'active').bool()
			assert ss.waiting + int(ss.sending) == field(item, 'pending').int()
			assert ss.stopped == (releases != 0)
			assert releases == field(item, 'releases').int()
			assert rs.queued_spans == field(item, 'queued').int()
			assert rs.dropped_spans == field(item, 'droppedSpans').u64()
			assert rs.dropped_measurements == field(item, 'droppedMeasurements').u64()
			assert rs.stopped == field(item, 'stopped').bool()
			assert recorder.pending(now, false) == field(item, 'closed').bool()
			assert recorder.pending(now, true) == field(item, 'partial').bool()
			steps++
		}
		assert sender.stats().waiting == 0 && !sender.stats().sending
		check_sender_batch(recorder.take(now, true)!, field(trace, 'remaining'))
		recorder.release()
	}
	assert traces.len == 11 && steps == field(result, 'steps').int() && calls == field(result, 'calls').int()
	assert steps == 105 && calls == 17
}

fn test_sender_stale_settlement_and_local_bounds() ! {
	mut r := ingest_recorder(1)!
	mut s := r.sender(.worker)!
	r.ingest(sender_input(1, 1, 1, 0))!
	for i in 0 .. ingest_send_limit {
		assert s.send(i == 0)!
	}
	if _ := s.send(true) {
		assert false
	}
	for now in [i64(-1), 9007199254740992] {
		if _ := s.dispatch(now, true) {
			assert false
		}
	}
	assert s.stats().waiting == ingest_send_limit && r.stats().queued_spans == 1
	first := s.dispatch(1, true)!
	assert first.kind == .deliver && first.ticket != 0 && r.stats().in_flight_metrics == 1
	if _ := r.sender(.page) {
		assert false
	}
	if _ := s.settle(0, true) {
		assert false
	}
	assert s.dispatch(1, true)!.kind == .busy
	assert s.send(true)!
	s.settle(first.ticket, false)!
	r.ingest(sender_input(2, 0, 1, 0))!
	for _ in 1 .. ingest_send_limit {
		assert s.dispatch(1, true)!.kind == .empty
	}
	second := s.dispatch(1, true)!
	assert second.kind == .deliver && second.ticket != first.ticket
	if _ := s.settle(first.ticket, true) {
		assert false
	}
	assert r.stats().in_flight_metrics == 1 && s.stats().sending
	s.settle(second.ticket, true)!
	if _ := s.settle(second.ticket, true) {
		assert false
	}
	assert s.dispatch(1, true)!.kind == .idle
	assert s.stats().refused == 1 && s.stats().delivered == 1
	assert r.stats().in_flight_metrics == 0
}

fn test_sender_page_rejection_before_release_and_authorized_facets() ! {
	mut source := ingest_recorder(5)!
	mut server := ingest_recorder(5)!
	mut pages := IngestPageBudgets{}
	mut page := source.sender(.page)!
	mut local := source.start_span('browser:p', 'x'.repeat(129), 10, 10)!
	assert local.finish(11, none)!
	assert page.send(true)!
	assert page.dispatch(10, false)!.kind == .requeued
	assert source.stats().queued_spans == 1
	assert page.send(true)!
	refused := page.dispatch(10, true)!
	assert refused.kind == .rejected && refused.batch is json2.Null
	assert source.stats().in_flight == 0 && page.stats().rejected == 1
	source.ingest(sender_input(1, 1, 2, 0))!
	assert page.send(true)!
	step := page.dispatch(10, true)!
	assert step.kind == .deliver && page.stats().omitted_metrics == 2
	assert server.ingest_page(mut pages, 10, 'p', true, {}, step.batch)!.written == 1
	page.settle(step.ticket, true)!
	assert server.stats().queued_measurements == 0
	mut workers := ingest_recorder(5)!
	mut worker := workers.sender(.worker)!
	workers.ingest(sender_input(2, 1, 1, 0))!
	assert worker.send(true)!
	send := worker.dispatch(10, true)!
	assert send.kind == .deliver
	assert server.ingest_worker('worker:local', send.batch)!.written == 1
	worker.settle(send.ticket, true)!
	assert server.stats().queued_spans == 2 && server.stats().queued_measurements == 1
}

fn test_ingest_sender_benchmark() ! {
	if os.getenv('HASHISH_INGEST_SENDER_BENCH') != '1' { return }
	input := sender_input(1, 1000, 1000, 0)
	mut samples := []i64{}
	for i in 0 .. 110 {
		mut r := ingest_recorder(2000)!
		mut s := r.sender(.worker)!
		assert r.ingest(input)! == 1000
		timer := time.new_stopwatch()
		assert s.send(true)!
		hold := s.dispatch(1, false)!
		assert s.send(true)!
		call := s.dispatch(1, true)!
		s.settle(call.ticket, true)!
		elapsed := timer.elapsed().nanoseconds()
		assert hold.kind == .requeued && call.kind == .deliver
		assert s.stats().requeued == 1 && s.stats().delivered == 1 && !r.pending(1, true)
		assert field(call.batch.as_map(), 'spans').as_array().len == 1000
		assert field(call.batch.as_map(), 'metrics').as_array().len == 1000
		if i >= 10 { samples << elapsed }
	}
	mut sorted := samples.clone()
	sorted.sort()
	println(encode(json2.Any({
		'warmup':  json2.Any(10)
		'samples': samples.len
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(samples.map(json2.Any(it)))
	})))
}
