module durable

import hashish.internal.model { digest, encode, field, parse_json, str_field }
import json2
import os
import time

struct QueryCase {
	store   int
	request map[string]json2.Any
	ok      bool
	value   json2.Any = json2.null
}

struct QueryResult {
	ok    bool
	value json2.Any = json2.null
}

fn query_batch(readers []JsonlReader, cases []QueryCase) []QueryResult {
	mut out := []QueryResult{cap: cases.len}
	for item in cases {
		value := readers[item.store].query(item.request) or {
			out << QueryResult{}
			continue
		}
		out << QueryResult{ ok: true, value: value }
	}
	return out
}

fn assert_query_batch(cases []QueryCase, results []QueryResult) {
	assert results.len == cases.len
	for i, item in cases {
		assert results[i].ok == item.ok, encode(item.request)
		assert digest(results[i].value) == digest(item.value), encode(item.request)
	}
}

fn test_reads_match_pi_before_and_after_recovery() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-jsonl-query.json').to_string()
	data := parse_json(raw)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut readers := []JsonlReader{}
	mut reopened := []JsonlReader{}
	mut cases := []QueryCase{}
	mut methods := map[string]bool{}
	mut errors := 0
	mut missing := 0
	for index, store in field(data, 'stores').as_array() {
		mut files := map[string]string{}
		for name, text in field(store.as_map(), 'files').as_map() { files[name] = text.str() }
		plan := recover_jsonl(files)!
		readers << plan.reader()
		reopened << recover_jsonl(plan.files)!.reader()
		for check in field(store.as_map(), 'checks').as_array() {
			request := parse_jsonl_request(encode(field(check.as_map(), 'request')))!
			ok := field(check.as_map(), 'ok').bool()
			expected := field(check.as_map(), 'value')
			assert ('value' in check.as_map()) == ok
			methods[str_field(request, 'op')] = true
			if !ok { errors++ } else if expected is json2.Null { missing++ }
			cases << QueryCase{ store: index, request: request, ok: ok, value: expected }
		}
	}
	assert readers.len == 3 && methods.len == 13 && cases.len == 175
	assert errors == 15 && missing == 28
	assert_query_batch(cases, query_batch(readers, cases))
	assert_query_batch(cases, query_batch(reopened, cases))
	if os.getenv('HASHISH_JSONL_QUERY_BENCH') != '1' { return }
	mut samples := []i64{cap: 100}
	for round in 0 .. 110 {
		timer := time.new_stopwatch()
		results := query_batch(readers, cases)
		elapsed := timer.elapsed().nanoseconds()
		assert_query_batch(cases, results)
		if round >= 10 { samples << elapsed }
	}
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'stores': json2.Any(readers.len)
		'requests': cases.len
		'errors': errors
		'missing': missing
		'samples': samples.len
		'warmup': 10
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
		'ns': json2.Any(samples.map(json2.Any(it)))
	}))
}

fn query_test_reader(writes string) !JsonlReader {
	store := recover_jsonl({
		'main.jsonl': '{"format":1,"type":"commit","seq":37,"writes":[' + writes + ']}\n'
	})!
	return store.reader()
}

fn test_request_shape_and_numeric_identity_are_strict() ! {
	good := '{\n  "op": "task",\n  "id": -9007199254740991\n}\n'
	assert query_id(parse_jsonl_request(good)!, 'id')! == -jsonl_safe_max
	assert parse_jsonl_request(good + ' '.repeat(jsonl_request_bytes - good.len))!.len == 2
	for text in ['{}' + ' '.repeat(jsonl_request_bytes - 1), '[]', 'true', '{}{}', '{"x":}',
		'{"op":"task","id":4,"\\u0069d":5}', '{"op":"task","id":1.0}', '{"op":"task","id":1e1}',
		'{"op":"task","id":9007199254740990.8}', '{"op":"a\nb"}', '['.repeat(65) + ']'.repeat(65)] {
		if _ := parse_jsonl_request(text) { assert false, text[..int_min(40, text.len)] }
	}
	reader := query_test_reader('')!
	for text in ['{}','{"op":"entry","id":-9007199254740992}', '{"op":"task","id":9007199254740992}',
		'{"op":"conversation","id":false}', '{"op":"entry","id":1,"conversationId":null}',
		'{"op":"entry","id":1,"value":"ignore"}', '{"op":"entry","id":"1"}',
		'{"op":"submissionByRequest","conversationId":1}', '{"op":"document","id":2}',
		'{"op":"document","id":2,"at":-1}', '{"op":"findDocument","address":{},"at":2}',
		'{"op":"scanDocuments","query":{"at":3,"scope":{"kind":"session","taskId":1}},"limit":1}',
		'{"op":"scanDocuments","query":{"at":3,"scope":{"kind":"conversation"}},"limit":1}',
		'{"op":"scanConversations","query":{"ownerTaskId":false},"limit":2}',
		'{"op":"scanEntries","query":{"conversationId":1},"cursor":{"after":false},"limit":2}',
		'{"op":"scanEntries","query":{"conversationId":1},"cursor":{"after":1,"order":2},"limit":2}',
		'{"op":"scanSubmissions","query":{"status":"running"},"limit":4}',
		'{"op":"scanTasks","query":{"state":"running"},"limit":4}',
		'{"op":"scanTasks","query":{"background":0},"limit":4}',
		'{"op":"scanTasks","query":{"order":"newest"},"limit":4}',
		'{"op":"scanTasks","query":{},"limit":257}', '{"op":"scanTasks","query":{},"limit":0}',
		'{"op":"scanTasks","query":{},"limit":3,"cursor":{}}',
		'{"op":"scanTasks","query":{},"limit":3,"cursor":{"after":1,"token":""}}',
		'{"op":"commit","writes":[]}'] {
		if _ := reader.query(parse_jsonl_request(text)!) { assert false, text }
	}
}

fn test_corrupt_fork_graph_never_hangs_or_yields_partial_pages() ! {
	for parent in ['null','{}','{"conversationId":1,"at":2}','{"conversationId":99,"at":3}',
		'{"conversationId":2,"at":3}','{"conversationId":2,"at":"bad"}'] {
		reader := query_test_reader('{"type":"conversation","value":{"id":1,"parent":' + parent +
			'}},{"type":"conversation","value":{"id":2,"parent":{"conversationId":1,"at":4}}},' +
			'{"type":"entry","value":{"id":5,"conversationId":1,"head":5}}')!
		for request in ['{"op":"scanEntries","query":{"conversationId":1},"limit":1}',
			'{"op":"findLatestHeadMarker","conversationId":1}', '{"op":"entry","id":5,"conversationId":1}'] {
			if _ := reader.query(parse_jsonl_request(request)!) { assert false, request }
		}
	}
}

fn test_query_pages_at_both_integer_limits_and_zero() ! {
	reader := query_test_reader('{"type":"conversation","value":{"id":42}},' +
		'{"type":"entry","value":{"id":9007199254740991,"conversationId":42}},' +
		'{"type":"entry","value":{"id":0,"conversationId":42,"head":0}},' +
		'{"type":"entry","value":{"id":-9007199254740991,"conversationId":42}}')!
	for order in ['ascending', 'descending'] {
		mut cursor := ''
		for index in 0 .. 3 {
			first := if index == 0 { ',"order":"' + order + '"' } else { '' }
			request := parse_jsonl_request('{"op":"scanEntries","query":{"conversationId":42' +
				first + '},"limit":1' + cursor + '}')!
			page := reader.query(request)!.as_map()
			rows := field(page, 'items').as_array()
			assert rows.len == 1
			factor := if order == 'ascending' { index - 1 } else { 1 - index }
			assert field(rows[0].as_map(), 'id').i64() == jsonl_safe_max * factor
			assert ('next' in page) == (index < 2)
			cursor = ',"cursor":' + encode(field(page, 'next'))
		}
		edge := if order == 'ascending' { jsonl_safe_max } else { -jsonl_safe_max }
		query := parse_jsonl_request('{"op":"scanEntries","query":{"conversationId":42},"limit":1,"cursor":{"order":"' +
			order + '","after":' + edge.str() + '}}')!
		assert encode(reader.query(query)!) == '{"items":[]}'
	}
	entry := reader.query(parse_jsonl_request('{"op":"entry","id":0,"conversationId":42}')!)!.as_map()
	assert field(entry, 'commitSeq').i64() == 37
}

fn test_cursor_cannot_skip_interleaved_fork_entries() ! {
	reader := query_test_reader('{"type":"conversation","value":{"id":1}},' +
		'{"type":"entry","value":{"id":40,"conversationId":1}},' +
		'{"type":"conversation","value":{"id":2,"parent":{"conversationId":1,"at":40}}},' +
		'{"type":"conversation","value":{"id":3,"parent":{"conversationId":2,"at":41}}},' +
		'{"type":"entry","value":{"id":5,"conversationId":3}}')!
	for order in ['ascending', 'descending'] {
		request := parse_jsonl_request('{"op":"scanEntries","limit":1,"query":{"conversationId":3,"order":"' +
			order + '"}}')!
		if _ := reader.query(request) { assert false }
	}
	// The fork is safe to scan when an upper bound excludes the out-of-order parent entry.
	page := reader.query(parse_jsonl_request('{"op":"scanEntries","query":{"conversationId":3,"maxEntryId":25},"limit":1}')!)!
	assert field(page.as_map(), 'items').as_array().len == 1
}
