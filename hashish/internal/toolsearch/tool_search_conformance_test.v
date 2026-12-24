module toolsearch

import json2

struct SearchSamples {
	revision string
	catalogs []SearchCatalogSample
}

struct SearchCatalogSample {
	tools []Tool
	cases []SearchCallSample
}

struct SearchCallSample {
	query   string
	limit   int
	result  json2.Any = json2.null
	refusal string
}

// Compare the full tool response, including output text, load order and
// absence of addTools for a miss. Each candidate set is already filtered.
fn test_pinned_deferred_tool_search() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/toolsearch/testdata/pi-tool-search.json').to_string()
	fixture := json2.decode[SearchSamples](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.catalogs.len == 14
	assert default_limit == 8
	mut calls := 0
	mut refusals := 0
	mut misses := 0
	for index, catalog in fixture.catalogs {
		for i, item in catalog.cases {
			calls++
			label := 'catalog ${index}, case ${i}, query ${item.query}, limit ${item.limit}'
			got := search(catalog.tools, item.query, item.limit) or {
				assert item.refusal != '' && err.msg() == item.refusal, '${label}: ${err.msg()}'
				refusals++
				continue
			}
			assert item.refusal == '', label
			assert json2.encode(got) == json2.encode(item.result), label
			if 'control' !in got.as_map() { misses++ }
		}
	}
	assert calls == 137
	assert refusals == 5
	assert misses == 14
}
