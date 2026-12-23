module telemetry

import hashish.internal.model { field, str_field }
import json2
import math
import os
import time

// Decode only the compact boundary recipes in the checked-in synthetic
// corpus. No such expansion occurs during validation.
fn ingest_expand(raw json2.Any) json2.Any {
	match raw {
		[]json2.Any { return json2.Any(raw.map(ingest_expand(it))) }
		map[string]json2.Any {
			if r'$text' in raw {
				pair := field(raw, r'$text').as_array()
				return pair[1].str().repeat(pair[0].int())
			}
			if r'$items' in raw {
				pair := field(raw, r'$items').as_array()
				value := ingest_expand(pair[1])
				return []json2.Any{len: pair[0].int(), init: value}
			}
			if r'$number' in raw {
				return match str_field(raw, r'$number') {
					'Infinity' { json2.Any(math.inf(1)) }
					'-Infinity' { json2.Any(math.inf(-1)) }
					else { json2.Any(math.nan()) }
				}
			}
			mut expanded := map[string]json2.Any{}
			if r'$fields' in raw {
				for i in 0 .. field(raw, r'$fields').int() {
					expanded['k' + i.str()] = i
				}
			} else {
				for key, value in raw {
					expanded[key] = ingest_expand(value)
				}
			}
			return expanded
		}
		else { return raw }
	}
}

fn ingest_accepted(target string, value json2.Any) bool {
	match target {
		'page' {
			validate_page_batch(value) or {
				assert err.msg() == 'Invalid page telemetry batch'
				return false
			}
		}
		'worker' {
			validate_worker_batch(value) or {
				assert err.msg() == 'Invalid worker telemetry batch'
				return false
			}
		}
		'receipt' {
			validate_ingest_receipt(value) or {
				assert err.msg() == 'Invalid telemetry receipt'
				return false
			}
		}
		else {
			assert false
		}
	}
	return true
}

fn test_ingest_batch_against_pinned_chord_and_schema() ! {
	bytes := $embed_file('@VMODROOT/hashish/internal/telemetry/testdata/pi-ingest-batch.json').to_string()
	fixture := json2.decode[map[string]json2.Any](bytes, strict: true)!
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert str_field(fixture, 'schemaTree') == '6dc9f7c94c4ade7b1ac80b7af17cb05ee0e89719'
	mut samples := map[string]int{}
	mut valid := map[string]int{}
	mut limits := []string{}
	for i, row in field(fixture, 'cases').as_array() {
		probe := row.as_map()
		target := str_field(probe, 'target')
		name := str_field(probe, 'name')
		accepted := field(probe, 'accepted').bool()
		value := ingest_expand(field(probe, 'value'))
		limit := str_field(probe, 'limit')
		samples[target]++
		if limit != '' {
			assert target == 'worker' && accepted
			limits << limit
		}
		actual := ingest_accepted(target, value)
		assert actual == (accepted && limit == ''), 'Case ' + i.str() + ' ' + target + ' ' + name
		if actual { valid[target]++ }
	}
	assert samples == {
		'page':    1008
		'worker':  1244
		'receipt': 51
	}
	assert valid == {
		'page':    427
		'worker':  538
		'receipt': 11
	}
	assert limits == ['vector', 'values', 'bytes']
}

fn ingest_sample(attributes map[string]json2.Any) json2.Any {
	return {
		'spans':   json2.Any([json2.Any({
			'id':         json2.Any('browser:1:1')
			'traceId':    't'
			'name':       'action'
			'startedMs':  100
			'endedMs':    500
			'attributes': attributes
			'events':     []json2.Any{}
			'links':      []json2.Any{}
			'status':     {
				'status': json2.Any('ok')
			}
		})])
		'metrics': []json2.Any{}
	}
}

fn test_ingest_batch_rejects_non_json_native_values_and_invalid_utf8() {
	assert ingest_text('�', 1, 1)
	assert !ingest_text('\xff', 1, 1)
	assert !ingest_text('host-\xf0\x9f', 1, 1024)
	for bad in [json2.Any(time.unix(0)), '\xff', '\xc0\xaf', '\xed\xa0\x80', '\xf4\x90\x80\x80',
		math.inf(1), math.nan(), f32(math.inf(-1)), json2.null] {
		assert !ingest_accepted('worker', ingest_sample({
			'v': bad
		}))
		assert !ingest_accepted('worker', ingest_sample({
			'v': json2.Any([bad])
		}))
	}
	assert !ingest_accepted('worker', ingest_sample({
		'\xff': json2.Any(0)
	}))
	for n in [json2.Any(i8(-1)), i16(2), i32(3), int(4), i64(-5), u8(6), u16(7), u32(8), u64(9),
		f32(0.5), f64(0.25)] {
		assert ingest_accepted('worker', ingest_sample({
			'v': n
		}))
	}
}

fn test_ingest_batch_exact_cumulative_wire_budgets() {
	mut budget := IngestBudget{}
	assert budget.accepts(ingest_sample({
		'v': json2.Any([json2.Any('')])
	}), 0)
	for extra in 0 .. 2 {
		text := 'x'.repeat(budget.bytes + extra)
		value := ingest_sample({
			'v': json2.Any([json2.Any(text)])
		})
		assert ingest_accepted('worker', value) == (extra == 0)
	}
	mut slots := IngestBudget{}
	assert slots.accepts(ingest_sample({
		'a': json2.Any([]json2.Any{})
		'b': json2.Any([]json2.Any{})
		'c': json2.Any([]json2.Any{})
		'd': json2.Any([]json2.Any{})
	}), 0)
	full := json2.Any([]json2.Any{len: ingest_vector_items, init: json2.Any(1)})
	for extra in 0 .. 2 {
		last := []json2.Any{len: slots.values - 3 * ingest_vector_items + extra, init: json2.Any(1)}
		value := ingest_sample({
			'a': full
			'b': full
			'c': full
			'd': json2.Any(last)
		})
		assert ingest_accepted('worker', value) == (extra == 0)
	}
}

fn test_ingest_batch_worker_measurement() ! {
	if os.getenv('HASHISH_INGEST_BATCH_BENCH') != '1' { return }
	span := json2.decode[json2.Any]('{"id":"s","traceId":"t","parentId":"p","name":"vroom.turn","startedMs":1,"endedMs":5,"attributes":{"phase":"test"},"events":[{"name":"start","timeMs":1,"attributes":{}}],"links":[{"traceId":"t2","spanId":"s2"}],"status":{"status":"ok"}}')!
	metric := json2.decode[json2.Any]('{"intervalMs":10000,"name":"vroom.latency","kind":"histogram","unit":"ms","attributes":{"phase":"test"},"count":3,"sum":9,"min":1,"max":6}')!
	for span_count in [0, worker_batch_rows] {
		raw := json2.Any({
			'spans':   json2.Any([]json2.Any{len: span_count, init: span})
			'metrics': json2.Any([]json2.Any{len: worker_batch_rows, init: metric})
		})
		mut samples := []i64{cap: 100}
		for i in 0 .. 110 {
			timer := time.new_stopwatch()
			validate_worker_batch(raw)!
			elapsed := timer.elapsed().nanoseconds()
			if i >= 10 { samples << elapsed }
		}
		mut sorted := samples.clone()
		sorted.sort()
		println(json2.encode({
			'spans':   json2.Any(span_count)
			'metrics': worker_batch_rows
			'samples': samples.len
			'warmup':  10
			'p50Ns':   sorted[49]
			'p95Ns':   sorted[94]
			'p99Ns':   sorted[98]
			'ns':      json2.Any(samples.map(json2.Any(it)))
		}))
	}
}
