module knowledge

import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, parse_json, str_field, valid_digest }
import json2

fn case_row(product string, id string, status string) map[string]json2.Any {
	return {
		'product':  json2.Any(product)
		'id':       id
		'stage':    'operations'
		'topic':    'ownership'
		'intent':   'route-exceptions'
		'status':   status
		'title':    'Review the queue'
		'decision': ''
		'evidence': [json2.Any({
			'source': json2.Any('Test delivery D-44')
		})]
	}
}

fn result_items(result json2.Any) []json2.Any {
	return field(result.as_map(), 'items').as_array()
}

fn test_identity_revision_and_semantic_prefix_are_distinct() ! {
	mut a := case_row('dispatch', 'delivery-31', 'open')
	b := case_row('returns', 'delivery-31', 'closed')
	rows := [json2.Any(a.clone()), json2.Any(b)]
	before := search(rows, {})!
	first := result_items(before)[0].as_map()
	second := result_items(before)[1].as_map()
	assert 'path' !in rows[0].as_map()
	assert valid_digest(str_field(before.as_map(), 'root'))
	assert str_field(first, 'fingerprint') == 'v1/operations/ownership/route-exceptions'
	assert str_field(first, 'fingerprint') == str_field(second, 'fingerprint')
	assert str_field(first, 'path') != str_field(second, 'path')
	assert str_field(first, 'revision') == digest(rows[0])
	assert str_field(second, 'revision') == digest(rows[1])
	assert encode(before) == encode(search(rows.reverse(), {})!)
	a['status'] = 'decided'
	a['decision'] = 'Ask the steward to verify the queue'
	after := search([json2.Any(a), json2.Any(b)], {})!
	assert str_field(after.as_map(), 'root') != str_field(before.as_map(), 'root')
	assert str_field(result_items(after)[0].as_map(), 'path') == str_field(first, 'path')
	assert str_field(result_items(after)[0].as_map(), 'revision') != str_field(first, 'revision')
	assert result_items(after)[1] == result_items(before)[1]
	// Reclassification cannot make a second current copy of the same case.
	a['intent'] = 'other'
	if _ := search([rows[0], json2.Any(a)], {}) {
		assert false
	}
}

fn test_permission_projection_precedes_root_counts_and_filters() ! {
	visible := json2.Any(case_row('dispatch', 'work', 'open'))
	hidden := json2.Any(case_row('returns', 'other', 'closed'))
	full := search([visible, hidden], {})!
	scoped := search([visible], {})!
	assert str_field(full.as_map(), 'root') != str_field(scoped.as_map(), 'root')
	for name, value in {
		'product': 'returns'
		'status':  'closed'
		'query':   'other'
	} {
		report := search([visible], {
			name: json2.Any(value)
		})!
		assert field(report.as_map(), 'total').int() == 1
		assert field(report.as_map(), 'matched').int() == 0
		assert str_field(report.as_map(), 'root') == str_field(scoped.as_map(), 'root')
		assert result_items(report).len == 0
	}
	empty := search([], {})!
	assert valid_digest(str_field(empty.as_map(), 'root'))
	assert field(empty.as_map(), 'total').int() == 0
	assert result_items(empty).len == 0
}

fn test_complete_prefix_boundaries_and_encoded_ids() ! {
	mut record := case_row('Hub/A', 'A_7.0', 'open')
	record['stage'] = 'R&D + Café/50%'
	other := case_row('Hub%2FA', 'A_7.0', 'closed')
	rows := [json2.Any(record), json2.Any(other)]
	only := search(rows, {
		'product': json2.Any('Hub/A')
	})!
	assert result_items(only).len == 1
	path := str_field(result_items(only)[0].as_map(), 'path')
	assert path == 'v1/R%26D%20%2B%20Caf%C3%A9%2F50%25/ownership/route-exceptions/Hub%2FA/A_7.0'
	assert result_items(search(rows, {
		'prefix': json2.Any(path)
	})!) == result_items(only)
	assert result_items(search(rows, {
		'stage': json2.Any('R&D + Café/50%')
	})!) == result_items(only)
	assert result_items(search(rows, {
		'prefix': json2.Any('v1/R%26D')
	})!).len == 0
	assert result_items(search(rows, {
		'prefix': json2.Any(path[..path.len - 1])
	})!).len == 0
	assert result_items(search(rows, {
		'product': json2.Any('hub/a')
	})!).len == 0
	assert result_items(search(rows, {
		'query': json2.Any('delivery d-44')
	})!).len == 2
	assert result_items(search(rows, {
		'query': json2.Any('evidence')
	})!).len == 0
	assert result_items(search(rows, {
		'query': json2.Any('*')
	})!).len == 0
	assert segment('..') == '%2E%2E'
	assert segment('%2E%2E') == '%252E%252E'
}

fn test_postings_and_compressed_paths_match_an_independent_scan() ! {
	mut rows := []json2.Any{}
	for i in 0 .. 72 {
		mut row := case_row('p-${i % 3}', 'case-${i}', ['open', 'decided', 'closed'][(i / 3) % 3])
		if i % 5 == 0 { row['stage'] = 'design' }
		if i % 4 == 0 { row['topic'] = 'privacy' }
		if i % 7 == 0 { row['intent'] = 'limit-retention' }
		if i % 11 != 0 { row['owner'] = 'Dispatch Desk' }
		if i % 13 != 0 { row['outcome'] = 'Resolve within 24h' }
		if i % 2 == 1 { row['title'] = 'Confirm an escalation' }
		rows << json2.Any(row)
	}
	idx := index_cases(rows)!
	options := {
		'stage':   'operations'
		'topic':   'ownership'
		'intent':  'route-exceptions'
		'status':  'decided'
		'product': 'p-0'
		'owner':   'Dispatch Desk'
		'outcome': 'Resolve within 24h'
		'prefix':  'v1/operations/ownership'
		'query':   'escalation'
	}
	for mask in 0 .. (1 << options.len) {
		mut filters := map[string]json2.Any{}
		for i, key in options.keys() {
			if mask & (1 << i) != 0 { filters[key] = options[key] }
		}
		mut expected := []int{}
		for i, entry in idx.entries {
			mut ok := true
			for name, value in filters {
				ok = ok && match name {
					'prefix' { entry.path.starts_with(value.str() + '/') }
					'query' { str_field(entry.row, 'title').contains(value.str()) }
					else { str_field(entry.row, name) == value.str() }
				}
			}
			if ok { expected << i }
		}
		assert idx.lookup(parse_query(filters)!) == expected, 'Filter combination ${mask}'
	}
}

fn test_optional_owner_and_outcome_are_exact_and_bounded() ! {
	mut assigned := case_row('dispatch', 'assigned', 'open')
	assigned['owner'] = 'Renée Liu'
	assigned['outcome'] = 'SLA = 90%'
	mut blank := case_row('dispatch', 'blank', 'open')
	blank['owner'] = ''
	blank['outcome'] = ''
	rows := [json2.Any(assigned), json2.Any(blank),
		json2.Any(case_row('dispatch', 'legacy', 'closed'))]
	assert result_items(search(rows, {})!).len == 3
	for name in ['owner', 'outcome'] {
		exact := str_field(assigned, name)
		report := search(rows, {
			name: json2.Any(exact)
		})!
		assert result_items(report).len == 1
		assert str_field(result_items(report)[0].as_map(), 'id') == 'assigned'
		for other in [exact.to_lower(), exact[..3]] {
			assert result_items(search(rows, {
				name: json2.Any(other)
			})!).len == 0
		}
	}
	for name in ['stage', 'owner', 'outcome'] {
		mut large := assigned.clone()
		maximum := 'é'.repeat(8192)
		large[name] = maximum
		report := search([json2.Any(large)], {
			name: json2.Any(maximum)
		})!
		assert result_items(report).len == 1
		for value in [json2.Any(maximum + '!'), json2.Any(''), json2.Any(42)] {
			if _ := search(rows, {
				name: value
			}) {
				assert false, name
			}
		}
		large[name] = maximum + '!'
		if _ := search([json2.Any(large)], {}) {
			assert false, name
		}
	}
}

fn test_bounded_results_and_invalid_filters() ! {
	mut rows := []json2.Any{}
	for i in 0 .. 501 { rows << json2.Any(case_row('dispatch', 'case-${i}', 'open')) }
	report := search(rows, {})!
	assert field(report.as_map(), 'total').int() == 501
	assert field(report.as_map(), 'matched').int() == 501
	assert field(report.as_map(), 'truncated').bool()
	assert result_items(report).len == 500
	assert !field(search(rows[..500], {})!.as_map(), 'truncated').bool()
	assert slug('abc-123') && slug('a'.repeat(64))
	for value in ['', 'a'.repeat(65), 'Upper', '-start', 'end-', 'a_b', 'a.b', 'a/b', 'á'] {
		assert !slug(value)
	}
	for raw in ['{"id":"abc"}', '{"topic":"Upper"}', '{"status":"hidden"}', '{"stage":null}',
		'{"intent":42}', '{"query":""}', '{"query":"  "}', '{"query":{"operator":"where"}}',
		'{"prefix":"v2"}', '{"prefix":"v1//x"}', '{"prefix":"v1/.."}', '{"prefix":"v1/%GG"}',
		'{"prefix":"v1/%2f"}', '{"prefix":"v1/%00"}', '{"prefix":"v1/x/y/z/a/b/c"}'] {
		if _ := search([], parse_json(raw)!.as_map()) {
			assert false, raw
		}
	}
	assert !contracts.knowledge_filter_size('query', 257)
	assert !contracts.knowledge_candidate(10, 2, 8, 8, 2, 2)
	assert !contracts.knowledge_candidate(10, 2, 8, 5, 2, 1)
	for bad in [json2.Any(json2.null), 3, parse_json('{}')!, json2.Any(case_row('p', 'c', 'unknown'))] {
		if _ := search([bad], {}) {
			assert false
		}
	}
}
