module toolsearch

import hashish.internal.model { field, string_list }
import json2

struct SegmentSamples {
	revision string
	inputs   []TokenSample
	catalogs []SegmentCatalog
}

struct TokenSample {
	text       string
	tokens     []string
	normalized string
}

struct SegmentCatalog {
	documents []SegmentDocument
	cases     []SegmentQuery
}

struct SegmentDocument {
	name string
	text string
}

struct SegmentQuery {
	query    string
	limit    int
	expected []string
}

fn test_pinned_icu_tokens_and_ranked_search() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/toolsearch/testdata/pi-segmentation.json').to_string()
	fixture := json2.decode[SegmentSamples](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.inputs.len == 227
	assert fixture.catalogs.len == 8
	for i, item in fixture.inputs {
		label := 'input ${i} (${item.text})'
		got := tokenize(item.text)!
		assert got == item.tokens, label
		assert normalize_name(item.text)! == item.normalized, label
	}
	mut calls := 0
	mut misses := 0
	for catalog in fixture.catalogs {
		mut tools := []Tool{}
		for doc in catalog.documents {
			tools << Tool{ name: doc.name, description: doc.text, deferred: true }
		}
		for item in catalog.cases {
			calls++
			result := search(tools, item.query, item.limit)!.as_map()
			loaded := string_list(field(result, 'details').as_map(), 'loaded')
			assert loaded == item.expected, item.query
			if item.expected.len == 0 {
				misses++
				assert 'control' !in result
			} else {
				assert string_list(field(result, 'control').as_map(), 'addTools') == loaded
			}
		}
	}
	assert calls == 75
	assert misses == 10
}

fn test_icu_distinct_term_limit_after_segmentation() ! {
	mut terms := []string{}
	for i in 0 .. 256 { terms << 'é${i}' }
	full := terms.join(' ')
	assert search_query(full + ' e\u03010')!.ids.len == 256
	search([]Tool{}, full + ' é999', 1) or {
		assert err.msg() == 'Too many tool search terms'
		return
	}
	assert false
}

fn test_icu_search_has_no_substring_fallback_or_unlisted_tools() ! {
	authorized := [Tool{ name: 'project', description: '北京', deferred: true }]
	miss := search(authorized, '北', 8)!
	assert 'control' !in miss.as_map()
	assert string_list(field(miss.as_map(), 'details').as_map(), 'loaded').len == 0
	hit := search(authorized, '北京', 8)!
	assert string_list(field(hit.as_map(), 'control').as_map(), 'addTools') == ['project']
	removed := search([]Tool{}, '北京', 8)!
	assert 'control' !in removed.as_map()
	assert !json2.encode(removed).contains('project')
}
