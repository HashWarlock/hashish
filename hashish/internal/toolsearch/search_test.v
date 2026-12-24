module toolsearch

import hashish.internal.model { field, parse_json, string_list }
import json2

fn test_identifier_boundaries_and_word_forms() {
	assert tokenize('listIssues for the GitHub_repo') == ['list', 'issue', 'git', 'hub', 'repo']
	assert tokenize('searches queries HTTPServer') == ['search', 'query', 'http', 'server']
	assert tokenize('repo.issues/search:queries') == ['repo', 'issue', 'search', 'query']
	assert tokenize('API2Gateway API2Boxes') == ['api2', 'gateway', 'api2', 'box']
	assert tokenize('classes wishes boxes prizes glass cafés') == ['class', 'wish', 'box', 'priz',
		'glass', 'cafés']
	assert tokenize('搜索GitHub_repoIssues résumé cafés') == ['搜索', 'git', 'hub', 'repo',
		'issue', 'résumé', 'cafés']
	assert tokenize('CAFÉ cafe\u0301') == ['café', 'café']
	assert tokenize('\t，。!? 😀 ') == []string{}
	assert tokenize('문서 검색') == ['문서', '검색']
	assert trim_space('\ufeff\u00a0done\u2028') == 'done'
	assert trim_space('\u0085') == '\u0085'
	for mark, choices in composition_pairs {
		pairs := choices.runes()
		assert pairs.len % 2 == 0
		for i := 0; i < pairs.len; i += 2 {
			assert compose(pairs[i], rune(mark)) == pairs[i + 1]
		}
	}
}

fn test_schema_shared_alias_cycle_and_escape() ! {
	parameters := parse_json(r'{
		"properties": {
			"start":{"$ref":"#/$defs/a~1b~0"},
			"again":{"$ref":"#//%24defs/a%2Fb~0"},
			"top":{"$ref":"#"},
			"external":{"$ref":"https://example.invalid/ignore"},
			"malformed":{"$ref":"#/$defs/%ff"},
			"outside":{"$ref":"#/$defs/list/0"}
		},
		"$defs":{
			"a/b~": {
				"description":"inventory",
				"properties":{
					"owner":{"items":{"$ref":"#/$defs/a~1b~0"}},
					"mode":{
						"anyOf":[{"description":"single"}],
						"oneOf":[{"description":"group"}],
						"allOf":[{"description":"bulk"}]
					}
				}
			},
			"unused":{"description":"forecast"},
			"list":[{"description":"forecast"}]
		}
	}')!
	tool := Tool{ name: 'inspect', description: 'Read', parameters: parameters }
	text, _ := search_text(tool)!
	assert text == 'Read start inventory owner mode single group bulk again top external malformed outside'
	miss := search([tool], 'forecast', 1)!
	assert 'control' !in miss.as_map()
}

fn test_ranking_is_stable_and_uses_unique_query_terms() ! {
	tools := [
		Tool{ name: 'mcp__app__thread_read', description: 'Read messages' },
		Tool{ name: 'audit', description: 'Read thread history' },
		Tool{ name: 'mcp__files__read', description: 'Thread records' },
		Tool{ name: 'b', description: 'Read messages' },
		Tool{ name: 'a', description: 'Read messages' },
	]
	assert rank(tools, 'app__thread_read', 1)! == [0]
	assert rank(tools, 'thread read', 1)! == [0]
	assert rank(tools, 'read', 1)! == [2]
	assert rank(tools, 'messages', 5)! == [0, 3, 4]
	assert rank(tools, 'read read history', 1)! == [1]
	result := search(tools, 'messages', 2)!
	loaded := string_list(field(result.as_map(), 'details').as_map(), 'loaded')
	assert loaded == ['mcp__app__thread_read', 'b']
}

fn expect_refusal(tools []Tool, query string, message string) {
	search(tools, query, 1) or {
		assert err.msg() == message
		return
	}
	assert false, 'Expected ${message}'
}

fn test_tool_and_query_limits() {
	tool := Tool{ name: 'read' }
	expect_refusal([tool], '\ufeff\u3000', 'query must not be empty')
	expect_refusal([tool], 'x'.repeat(max_query_bytes + 1), 'Invalid tool search query')
	expect_refusal([tool], [u8(255)].bytestr(), 'Invalid tool search query')
	mut words := []string{}
	for i in 0 .. max_query_terms + 1 { words << 'word${i}' }
	expect_refusal([tool], words.join(' '), 'Too many tool search terms')
	expect_refusal([]Tool{len: max_tools + 1, init: tool}, 'read', 'Tool catalog exceeds the search limit')
	expect_refusal([tool, tool], 'read', 'Invalid or duplicate tool name')
	expect_refusal([Tool{ name: 'x'.repeat(max_name_bytes + 1) }], 'read', 'Invalid or duplicate tool name')
	expect_refusal([Tool{ name: 'read', description: 'x'.repeat(max_text_bytes + 1) }], 'read',
		'Invalid or excessive tool search text')
}

fn test_schema_traversal_rejects_excessive_depth_width_and_pointer_size() {
	mut deep := json2.Any({
		'description': json2.Any('too deep')
	})
	for _ in 0 .. max_schema_depth + 1 {
		deep = json2.Any({
			'items': deep
		})
	}
	wide := json2.Any({
		'allOf': json2.Any([]json2.Any{len: max_schema_visits, init: json2.null})
	})
	for schema in [deep, wide] {
		expect_refusal([Tool{ name: 'read', parameters: schema }], 'read',
			'Tool search schema exceeds traversal limits')
	}
	ref := json2.Any({
		r'$ref': json2.Any('#/' + 'z'.repeat(max_pointer_bytes))
	})
	expect_refusal([Tool{ name: 'read', parameters: ref }], 'read', 'Excessive tool search reference')
}
