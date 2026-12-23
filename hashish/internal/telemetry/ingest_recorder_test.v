module telemetry

import hashish.internal.model { encode, field, parse_json, str_field }
import json2
import os
import time

// JSON numbers in the oracle can be integral even when V computed a sum as
// f64. Compare numbers exactly, arrays in order and objects by their keys.
fn recorder_same(a json2.Any, b json2.Any) bool {
	if ingest_number(a) && ingest_number(b) { return a.f64() == b.f64() }
	if a is map[string]json2.Any && b is map[string]json2.Any {
		if a.len != b.len { return false }
		for k, v in a {
			if k !in b || !recorder_same(v, field(b, k)) { return false }
		}
		return true
	}
	if a is []json2.Any && b is []json2.Any {
		if a.len != b.len { return false }
		for i, v in a {
			if !recorder_same(v, b[i]) { return false }
		}
		return true
	}
	return a == b
}

fn recorder_receipt(result IngestReceipt) json2.Any {
	return { 'written': json2.Any(result.written), 'dropped': result.dropped }
}

fn test_ingest_recorder_pinned_traces() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/telemetry/testdata/pi-ingest-recorder.json').to_string()
	oracle := parse_json(raw)!.as_map()
	assert str_field(oracle, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert field(oracle, 'intervalMs').int() == ingest_interval_ms
	assert field(oracle, 'pageSpansPerMinute').int() == page_spans_per_minute
	traces := field(oracle, 'traces').as_array()
	mut steps, mut page_calls, mut takes := 0, 0, 0
	for sample in traces {
		trace := sample.as_map()
		name := str_field(trace, 'name')
		capacity := field(trace, 'capacity').int()
		mut r := ingest_recorder(capacity)!
		mut owners := map[string]IngestPageBudgets{}
		mut held := json2.Any(json2.null)
		for frame in field(trace, 'frames').as_array() {
			row := frame.as_map()
			now := field(row, 'now').i64()
			step := field(row, 'action').as_map()
			op := str_field(step, 'op')
			input := field(step, 'batch')
			mut result := json2.Any(json2.null)
			match op {
				'ingest' { result = json2.Any(r.ingest(input)!) }
				'measure' {
					unit := if 'unit' in step { ?string(str_field(step, 'unit')) } else { none }
					r.measure(now, str_field(step, 'kind'), str_field(step, 'name'),
						field(step, 'value').f64(), field(step, 'attrs').as_map(), unit)!
				}
				'take' {
					takes++
					held = if 'limit' in step {
						r.take(now, field(step, 'partial').bool(), limit: field(step, 'limit').int())!
					} else {
						r.take(now, field(step, 'partial').bool())!
					}
					result = held
				}
				'release' { r.release() }
				'requeue' {
					r.release()
					result = json2.Any(r.ingest(held)!)
				}
				'stop' { r.stop(field(step, 'discard').bool()) }
				'worker' {
					host := if str_field(step, 'principal') == 'worker' { 'worker:local' } else { '' }
					if receipt := r.ingest_worker(host, input) {
						result = recorder_receipt(receipt)
					} else {
						assert host == ''
						result = 'denied'
					}
				}
				'page' {
					who := if 'principal' in step { str_field(step, 'principal') } else { 'viewer' }
					mut pages := owners[who] or { IngestPageBudgets{} }
					mut attrs := map[string]json2.Any{}
					if who != 'anonymous' {
						attrs['chord.principal'] = who
						attrs['user.name'] = 'Approved'
					}
					page := str_field(step, 'page')
					copies := field(step, 'copies').int()
					batch := if copies == 0 {
						input
					} else {
						first := field(input.as_map(), 'spans').as_array()[0]
						json2.Any({ 'spans': json2.Any([]json2.Any{len: copies, init: first}) })
					}
					count := if 'repeat' in step { field(step, 'repeat').int() } else { 1 }
					mut written, mut dropped := 0, 0
					for i in 0 .. count {
						id := if field(step, 'unique').bool() { page + i.str() } else { page }
						receipt := r.ingest_page(mut pages, now, id, who != 'denied', attrs, batch) or {
							assert who == 'denied'
							result = 'denied'
							break
						}
						page_calls++
						written += receipt.written
						dropped += receipt.dropped
					}
					owners[who] = pages
					if who != 'denied' { result = recorder_receipt(IngestReceipt{written, dropped}) }
				}
				else { assert false, op }
			}
			steps++
			expected := field(row, 'result')
			assert recorder_same(result, expected), name + ' ' + op + ' got ' + encode(result)
			stats := r.stats()
			assert stats.queued_spans == field(row, 'queued').int(), name
			assert stats.queued_spans + stats.in_flight <= capacity
			assert stats.queued_measurements + stats.in_flight_metrics <= capacity
			assert stats.dropped_spans == field(row, 'droppedSpans').u64(), name
			assert stats.dropped_measurements == field(row, 'droppedMeasurements').u64(), name
			assert stats.stopped == field(row, 'stopped').bool(), name
			assert r.pending(now, false) == field(row, 'pending').bool(), name
			assert r.pending(now, true) == field(row, 'partial').bool(), name
		}
	}
	assert [traces.len, steps, takes, page_calls] == [12, 90, 24, 1033]
}

fn recorder_sample_batch() !json2.Any {
	return parse_json('{"spans":[{"id":"browser:p:1","traceId":"browser:p:1","name":"view","startedMs":1,"endedMs":2,"attributes":{"a":true},"events":[],"links":[],"status":{"status":"ok"}}],"metrics":[{"name":"items","kind":"counter","attributes":{},"intervalMs":0,"count":1,"sum":1,"min":1,"max":1}]}')!
}

fn test_recorder_invalid_inputs_and_unsafe_arithmetic_do_not_corrupt_queues() ! {
	if _ := ingest_recorder(-1) { assert false }
	mut r := ingest_recorder(2)!
	mut sample := recorder_sample_batch()!.as_map()
	mut metric := field(sample, 'metrics').as_array()[0].as_map()
	metric['count'] = -1
	sample['metrics'] = [json2.Any(metric)]
	if _ := r.ingest(sample) { assert false }
	if _ := r.ingest_worker('worker', sample) { assert false }
	assert r.stats() == IngestRecorderStats{}
	sample['spans'] = []json2.Any{}
	metric['count'] = i64(9007199254740991)
	sample['metrics'] = [json2.Any(metric)]
	r.ingest(sample)!
	r.measure(5, 'counter', 'items', 2, {}, none)!
	metric['count'] = i64(9007199254740992)
	sample['metrics'] = [json2.Any(metric)]
	r.ingest(sample)!
	r.measure(5, 'counter', 'sum', 1e308, {}, none)!
	r.measure(5, 'counter', 'sum', 1e308, {}, none)!
	assert r.stats().dropped_measurements == 3
	if _ := r.take(5, true, limit: -1) { assert false }
	rows := field(r.take(5, true)!.as_map(), 'metrics').as_array()
	assert rows.len == 2 && field(rows[0].as_map(), 'count').i64() == 9007199254740991
	assert field(rows[0].as_map(), 'sum').int() == 1 && field(rows[1].as_map(), 'sum').f64() == 1e308
}

fn test_recorder_detaches_records_and_normalizes_attribute_numbers() ! {
	mut r := ingest_recorder(4)!
	batch := recorder_sample_batch()!
	r.ingest(batch)!
	mut attr := field(field(batch.as_map(), 'spans').as_array()[0].as_map(), 'attributes').as_map()
	attr['a'] = false
	for n in [json2.Any(1), json2.Any(1.0), json2.Any('1'), json2.Any(1.0000000000000002)] {
		r.measure(10000, 'counter', 'test', 2, { 'item': n }, none)!
	}
	out := r.take(19999, true)!.as_map()
	span := field(out, 'spans').as_array()[0].as_map()
	assert field(field(span, 'attributes').as_map(), 'a').bool()
	rows := field(out, 'metrics').as_array()
	assert rows.len == 4 && field(rows[1].as_map(), 'count').int() == 2
}

fn test_ingest_recorder_benchmark() ! {
	if os.getenv('HASHISH_INGEST_RECORDER_BENCH') != '1' { return }
	batch := recorder_sample_batch()!.as_map()
	span := field(batch, 'spans').as_array()[0]
	mut rows := []json2.Any{}
	for i in 0 .. 1000 {
		mut row := field(batch, 'metrics').as_array()[0].as_map().clone()
		row['name'] = 'counter.' + (i % 100).str()
		rows << json2.Any(row)
	}
	input := json2.Any({
		'spans':   json2.Any([]json2.Any{len: 1000, init: span})
		'metrics': rows
	})
	mut samples := []i64{}
	for i in 0 .. 110 {
		mut r := ingest_recorder(1000)!
		timer := time.new_stopwatch()
		receipt := r.ingest_worker('worker:local', input)!
		out := r.take(10000, false, limit: 1000)!.as_map()
		r.release()
		elapsed := timer.elapsed().nanoseconds()
		assert receipt.written == 1000 && receipt.dropped == 0
		assert field(out, 'spans').as_array().len == 1000 && !r.pending(10000, true)
		values := field(out, 'metrics').as_array()
		assert values.len == 100 && values.all(field(it.as_map(), 'count').int() == 10)
		if i >= 10 { samples << elapsed }
	}
	mut sorted := samples.clone()
	sorted.sort()
	println(encode(json2.Any({
		'warmup': json2.Any(10)
		'samples': samples.len
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
		'ns': json2.Any(samples.map(json2.Any(it)))
	})))
}
