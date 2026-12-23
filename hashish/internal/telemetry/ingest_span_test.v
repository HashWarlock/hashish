module telemetry

import hashish.internal.model { encode, field, parse_json, registry_entries, render, str_field }
import json2
import os
import time

// JS stores each number as binary64. Normalize numeric types without
// rounding timestamps or discarding unexpected output fields.
fn span_numeric(value json2.Any) json2.Any {
	match value {
		map[string]json2.Any {
			mut out := map[string]json2.Any{}
			for k, v in value { out[k] = span_numeric(v) }
			return out
		}
		[]json2.Any { return value.map(span_numeric(it)) }
		else {
			if ingest_number(value) { return value.f64() }
			return value
		}
	}
}

fn test_span_lifecycle_against_chord() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/telemetry/testdata/pi-ingest-span.json').to_string()
	oracle := parse_json(raw)!.as_map()
	assert str_field(oracle, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut clock := ingest_clock(field(oracle, 'origin').f64())!
	capacity := field(oracle, 'capacity').int()
	mut page := ingest_recorder(capacity)!
	mut worker := ingest_recorder(capacity)!
	mut contexts := map[string]IngestContext{}
	mut handles := map[string]&IngestSpan{}
	steps := field(oracle, 'steps').as_array()
	mut starts, mut takes := 0, 0
	for i, frame in steps {
		row := frame.as_map()
		step := field(row, 'action').as_map()
		mono := field(row, 'mono').f64()
		wall := field(row, 'wall').i64()
		ref := str_field(step, 'ref')
		is_worker := str_field(step, 'owner') == 'worker'
		mut recorder := if is_worker { worker } else { page }
		mut result := json2.Any(json2.null)
		match str_field(step, 'op') {
			'extract' { contexts[ref] = ingest_extract(field(step, 'carrier')) }
			'inject' {}
			'start' {
				starts++
				parent := str_field(step, 'parent')
				opt := registry_entries(step, 'options')
				mut attrs := registry_entries(opt, 'attributes')
				mut links := []IngestSpanLink{}
				if 'links' in step {
					for item in field(step, 'links').as_array() {
						link := item.as_map()
						links << IngestSpanLink{contexts[str_field(link, 'to')], registry_entries(link, 'attrs')}
					}
				}
				options := IngestSpanOptions{
					parent:     contexts[parent]
					attributes: attrs
					links:      links
				}
				scope := if is_worker { 'worker:test' } else { str_field(step, 'scope') }
				mut started := if mut parent_handle := handles[parent] {
					at := if parent_handle.active() { clock.now(wall, mono)! } else { 0.0 }
					parent_handle.child(ref, at, mono, options)!
				} else {
					at := if recorder.stopped { 0.0 } else { clock.now(wall, mono)! }
					recorder.start_span(scope, ref, at, mono, options)!
				}
				handles[ref] = started
				contexts[ref] = started.context
				if 'labels' in attrs {
					mut labels := field(attrs, 'labels').as_array()
					labels[0] = 'changed'
				}
			}
			'attributes','event','link','status','finish' {
				mut span := handles[ref] or { return error('Unknown span') }
				attrs := registry_entries(step, 'attrs')
				match str_field(step, 'op') {
					'attributes' { span.set_attributes(attrs)! }
					'event' { span.add_event(mono, str_field(step, 'name'), attrs)! }
					'link' { span.add_link(IngestSpanLink{contexts[str_field(step, 'to')], attrs})! }
					'status' { span.set_status(field(step, 'value').as_map())! }
					else {
						if 'failure' in step {
							span.finish(mono, field(step, 'failure').as_map())!
						} else {
							span.finish(mono, none)!
						}
					}
				}
			}
			'take' {
				result = recorder.take(wall, true)!
				takes++
			}
			'release' { recorder.release() }
			'stop' { recorder.stop(false) }
			else { assert false }
		}
		if ref != '' { result = contexts[ref].inject() }
		expected := field(row, 'result')
		assert render(span_numeric(result), .canonical) == render(span_numeric(expected), .canonical),
			'step ' + i.str() + ' actual ' + encode(result) + ' expected ' + encode(expected)
		for j, stats in [page.stats(), worker.stats()] {
			state := field(row, 'state').as_array()[j].as_array()
			assert stats.queued_spans == state[0].int() && stats.dropped_spans == state[1].u64()
				&& stats.stopped == state[2].bool(), i.str()
		}
	}
	assert [steps.len, starts, takes] == [48, 10, 6]
}

fn test_span_rejects_bad_times_without_publishing_partials_or_consuming_a_sequence() ! {
	mut recorder := ingest_recorder(2)!
	if _ := recorder.start_span('local', 'invalid', -1, 0) { assert false }
	mut span := recorder.start_span('local', 'test', 100, 5)!
	assert str_field(span.context.inject().as_map(), 'pi-sqlite-span') == 'local:1'
	if _ := span.add_event(4, 'bad', {}) { assert false }
	if _ := span.set_status({ 'status': json2.Any('invalid') }) { assert false }
	if _ := span.finish(4, none) { assert false }
	assert recorder.stats().queued_spans == 0
	assert span.finish(6, none)!
	assert !span.finish(7, none)!
	assert recorder.stats().queued_spans == 1
	mut inert := span.child('late', 110, 10)!
	assert inert.context.inject() is json2.Null
	assert !inert.finish(11, none)!
	assert str_field(span.context.inject().as_map(), 'pi-sqlite-span') == 'local:1'
}

fn test_local_span_benchmark() ! {
	if os.getenv('HASHISH_INGEST_SPAN_BENCH') != '1' { return }
	mut samples := []i64{}
	for turn in 0 .. 110 {
		mut r := ingest_recorder(100)!
		timer := time.new_stopwatch()
		for i in 0 .. 50 {
			mut parent := r.start_span('worker:local', 'parent', 1000, 0)!
			mut child := parent.child('child', 1001, 1, attributes: { 'index': json2.Any(i) })!
			child.add_event(1.5, 'ready', {})!
			child.finish(2, none)!
			parent.finish(3, none)!
		}
		out := r.take(2000, true)!.as_map()
		r.release()
		ns := timer.elapsed().nanoseconds()
		spans := field(out, 'spans').as_array()
		assert spans.len == 100 && r.stats().dropped_spans == 0
		for i in 0 .. 50 {
			child := spans[2 * i].as_map()
			parent := spans[2 * i + 1].as_map()
			assert field(child, 'parentId') == field(parent, 'id') && field(child, 'events').as_array().len == 1
		}
		if turn >= 10 { samples << ns }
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
