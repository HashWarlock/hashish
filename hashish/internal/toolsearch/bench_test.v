module toolsearch

import hashish.internal.model { field, parse_json, string_list }
import json2
import os
import time

// Rebuild the index and produce a full response for each call. One in
// sixteen tools covers every query term. Every tool covers the schema term.
fn test_tool_search_benchmark() ! {
	if os.getenv('HASHISH_TOOL_SEARCH_BENCH') != '1' { return }
	mut batch := measure_search('reconciliation receipt', 'Read posted receipt', 'Read posted document')!
	batch['unicode'] = measure_search('reconciliation 北京 café ภาษา', '北京 Cafe\u0301 ภาษาไทย',
		'上海 โรงเรียน δοκιμή')!
	println(json2.encode(batch))
}

fn measure_search(query string, primary string, other string) !map[string]json2.Any {
	schema := parse_json(r'{"properties":{"options":{"$ref":"#/$defs/options"}},"$defs":{"options":{"properties":{"mode":{"description":"Reconciliation mode"}}}}}')!
	mut tools := []Tool{}
	mut expected := []string{}
	for i in 0 .. 256 {
		name := 'mcp__board_${i}__read_record'
		tools << Tool{
			name:        name
			description: if i % 16 == 0 { primary } else { other }
			parameters:  schema
			deferred:    true
		}
		if i % 16 == 0 && expected.len < 8 { expected << name }
	}
	assert rank(tools, query, tools.len)!.len == 256
	warmup, samples := 10, 100
	mut ns := []i64{cap: samples}
	mut timer := time.new_stopwatch()
	for i in 0 .. warmup + samples {
		timer.restart()
		response := search(tools, query, default_limit)!
		elapsed := timer.elapsed().nanoseconds()
		details := field(response.as_map(), 'details').as_map()
		assert string_list(details, 'loaded') == expected
		assert string_list(field(response.as_map(), 'control').as_map(), 'addTools') == expected
		if i >= warmup { ns << elapsed }
	}
	assert ns.len == samples && ns.all(it > 0)
	mut sorted := ns.clone()
	sorted.sort()
	return {
		'tools':   json2.Any(tools.len)
		'matches': tools.len
		'loaded':  expected.len
		'warmup':  warmup
		'samples': samples
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
	}
}
