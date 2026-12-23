module durable

import hashish.internal.model { field, str_field }
import json2
import math
import os
import time

fn test_jsonl_codec_handles_complete_lines() ! {
	line := '{"format":1,"type":"commit","seq":1,"writes":[{"type":"entry","value":{"id":2,"data":"🚦\\n"}}]}'
	marker := jsonl_marker(line)!
	assert jsonl_line(marker)! == line + '\n'
	if _ := jsonl_sidecar(line) {
		assert false
	}
	if _ := jsonl_marker(line + '\n') {
		assert false
	}
	assert jsonl_line(jsonl_marker(line + '\r')!)! == line + '\n'
	duplicate := '{"format":1,"type":"commit","seq":1,"writes":[{"type":"entry","value":{"id":2,"data":{"x":"secret","\\u0078":"secret"}}}]}'
	for invalid in [duplicate, duplicate.replace(r'"\u0078"', '"x"'), line.replace('🚦', '\xff'),
		line.replace('🚦', r'\ud800'), line.replace('"seq"', '"seq":2,"seq"'),
		line.replace('"data":', '"infinite":1e999,"data":'), line.replace('"data":', '"data":\t\n')] {
		if _ := jsonl_marker(invalid) {
			assert false, invalid
		} else {
			assert err.msg() == jsonl_invalid
		}
	}
}

fn test_jsonl_line_rejects_non_json_native_values() ! {
	mut value := {
		'format': json2.Any(1)
		'type':   json2.Any('commit')
		'seq':    json2.Any(1)
		'writes': json2.Any([]json2.Any{})
	}
	for invalid in [json2.Any(math.inf(1)), json2.Any(math.inf(-1)), json2.Any(math.nan()),
		json2.Any(time.now()), json2.Any('\xc0'), json2.Any({
			'\xff': json2.Any(true)
		})] {
		value['metadata'] = [invalid]
		if _ := jsonl_line(value) {
			assert false
		}
	}
	value['metadata'] = 'valid'
	for n in [json2.Any(max_u64), json2.Any(i64(9_007_199_254_740_992)), json2.Any(-1), json2.Any(1.5),
		json2.Any('1')] {
		value['seq'] = n
		if _ := jsonl_line(value) {
			assert false
		}
	}
	value['seq'] = i64(9_007_199_254_740_991)
	assert field(jsonl_marker(jsonl_line(value)!.trim_right('\n'))!, 'seq').i64() == 9_007_199_254_740_991
	assert str_field(value, 'type') == 'commit'
}

fn jsonl_probe(target string, line string) !map[string]json2.Any {
	if target == 'marker' { return jsonl_marker(line)! }
	if target == 'sidecar' { return jsonl_sidecar(line)! }
	return error('Invalid fixture target')
}

fn test_jsonl_codec_against_the_two_pinned_parsers() ! {
	bytes := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-jsonl-codec.json').to_string()
	fixture := json2.decode[map[string]json2.Any](bytes, strict: true)!
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert str_field(fixture, 'tree') == '0cb8e4db10cdb14bf16307b4cd1d46a481e0f613'
	mut samples := map[string]int{}
	mut accepted := map[string]int{}
	mut limits := map[string]int{}
	for i, row in field(fixture, 'cases').as_array() {
		example := row.as_map()
		target := str_field(example, 'target')
		limit := str_field(example, 'limit')
		line := str_field(example, 'line')
		expected := field(example, 'output')
		assert target in ['marker', 'sidecar']
		assert expected is string || expected is json2.Null
		samples[target]++
		if limit != '' {
			assert expected is string
			limits[limit]++
		}
		record := jsonl_probe(target, line) or {
			assert err.msg() == jsonl_invalid
			assert expected is json2.Null || limit != '', 'Case ' + i.str()
			continue
		}
		assert expected is string && limit == '', 'Case ' + i.str()
		accepted[target]++
		out := jsonl_line(record)!
		assert out == expected.str(), 'Case ' + i.str()
		assert jsonl_line(jsonl_probe(target, out[..out.len - 1])!)! == out
	}
	assert samples == {
		'marker':  391
		'sidecar': 297
	}
	assert accepted == {
		'marker':  79
		'sidecar': 39
	}
	assert limits == {
		'duplicate': 8
		'line-feed': 2
		'nonfinite': 2
		'surrogate': 2
	}
}

fn test_jsonl_size_and_nesting_limits() ! {
	blank := '{"format":1,"type":"commit","seq":1,"writes":[],"note":""}'
	text := 'v'.repeat(jsonl_max_line_bytes - blank.len)
	line := blank.replace('""', '"' + text + '"')
	assert line.len == jsonl_max_line_bytes
	mut marker := jsonl_marker(line)!
	marker['note'] = text
	assert jsonl_line(marker)!.len == jsonl_max_line_bytes + 1
	if _ := jsonl_marker(line + ' ') {
		assert false
	}
	marker['note'] = text + 'x'
	if _ := jsonl_line(marker) {
		assert false
	}
	prefix := '{"format":1,"type":"commit","seq":1,"writes":[],"note":'
	nested := '['.repeat(jsonl_max_depth - 1) + '0' + ']'.repeat(jsonl_max_depth - 1)
	jsonl_marker(prefix + nested + '}')!
	if _ := jsonl_marker(prefix + '[' + nested + ']}') {
		assert false
	}
	full := prefix + '[' + '0,'.repeat(jsonl_max_values - 7) + '0]}'
	jsonl_marker(full)!
	if _ := jsonl_marker(full.replace('0]}', '0,0]}')) {
		assert false
	}
	marker['note'] = []json2.Any{len: jsonl_max_values - 6, init: json2.Any(0)}
	jsonl_line(marker)!
	marker['note'] = []json2.Any{len: jsonl_max_values - 5, init: json2.Any(0)}
	if _ := jsonl_line(marker) {
		assert false
	}
}

fn test_jsonl_codec_measurement() ! {
	if os.getenv('HASHISH_JSONL_CODEC_BENCH') != '1' { return }
	mut writes := []string{}
	for i in 2 .. 130 {
		writes << '{"type":"entry","value":{"id":' + i.str() + ',"conversationId":1,"kind":"pi.user","data":{"text":"Product action recorded."}}}'
	}
	marker := '{"format":1,"type":"commit","seq":1,"writes":[' + writes.join(',') + ']}'
	sidecar := '{"format":1,"type":"record","seq":1,"ordinal":0,"payload":{"type":"document","id":1,"content":{"kind":"base","version":1,"value":{"text":"' + 'v'.repeat(65_536) + '"}}}}'
	for target, line in {
		'marker':  marker
		'sidecar': sidecar
	} {
		normalized := line + '\n'
		mut samples := []i64{cap: 100}
		for i in 0 .. 110 {
			timer := time.new_stopwatch()
			out := jsonl_line(jsonl_probe(target, line)!)!
			elapsed := timer.elapsed().nanoseconds()
			assert out == normalized
			if i >= 10 { samples << elapsed }
		}
		mut sorted := samples.clone()
		sorted.sort()
		println(json2.encode({
			'record':  json2.Any(target)
			'bytes':   line.len
			'samples': samples.len
			'warmup':  10
			'p50Ns':   sorted[49]
			'p95Ns':   sorted[94]
			'p99Ns':   sorted[98]
			'ns':      json2.Any(samples.map(json2.Any(it)))
		}))
	}
}
