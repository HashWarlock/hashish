module toolsearch

import hashish.internal.contracts
import hashish.internal.model { discovery_arguments, field, str_field, string_list }
import json2

struct DiscoveryFixture {
	revision string
	catalogs []DiscoveryCatalog
}

struct DiscoveryCatalog {
	catalog []Tool
	traces  []DiscoveryTrace
}

struct DiscoveryTrace {
	limit   int
	steps   []DiscoveryStep
	offers  []DiscoveryOffer
	invoked []string
}

struct DiscoveryStep {
	name   string
	args   map[string]json2.Any
	result json2.Any = json2.null
}

struct DiscoveryOffer {
	offered   []string
	remaining []string
	added     []string
}

fn test_discovery_contract_boundaries() {
	for mask in 0 .. 8 {
		for limit in [min_int, -1, 0, 1, 2, 3, 4, 5, max_int] {
			for available in [min_int, -1, 0, 1, 2, 30, 31, 32, max_int] {
				expected := mask == 7 && limit in [2, 3, 4] && available in 1 .. 32
				assert contracts.discovery_allowed((mask & 1) != 0, (mask & 2) != 0,
					(mask & 4) != 0, limit, available) == expected
			}
		}
	}
	for size in [min_int, -1, 0, 1, 2, 499, 500, 501, max_int] {
		for limit in [min_int, -1, 0, 1, 2, 7, 8, 9, max_int] {
			assert contracts.discovery_query(size, limit) == (size in 1 .. 501 && limit in 1 .. 9)
		}
	}
	assert contracts.discovery_query('é'.repeat(250).len, 1)
	assert !contracts.discovery_query('é'.repeat(251).len, 1)
}

// Pi plans each system delta from the previous transcript and the agent's
// post-round tools. Compare those offers at the start of each model turn,
// including the final text-only turn. The catalog is already authorized.
fn test_pinned_model_discovery_across_turns() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/toolsearch/testdata/pi-tool-discovery.json').to_string()
	fixture := json2.decode[DiscoveryFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.catalogs.len == 5
	mut traces, offers, calls, misses, loaded, reads := 0, 0, 0, 0, 0, 0
	for group, sample in fixture.catalogs {
		mut catalog := [Tool{ name: 'tool_search' }]
		catalog << sample.catalog
		for index, trace in sample.traces {
			traces++
			assert contracts.discovery_allowed(true, true, true, trace.limit, sample.catalog.len)
			assert trace.offers.len == trace.steps.len + 1
			mut selection := Selection{}
			mut prior := []string{}
			mut invoked := []string{}
			for turn, expected in trace.offers {
				offers++
				label := 'catalog ${group}, trace ${index}, turn ${turn}'
				offered := selection.offered(catalog).map(it.name)
				remaining := selection.remaining(catalog)
				assert offered == expected.offered, label
				assert remaining.map(it.name) == expected.remaining, label
				assert offered.len == prior.len + expected.added.len, label
				assert offered[..prior.len] == prior && offered[prior.len..] == expected.added, label
				if turn == 0 { assert offered == ['tool_search'], label }
				if turn == trace.steps.len { break }
				prior = offered.clone()
				step := trace.steps[turn]
				assert contracts.read_slot(trace.limit, turn, false), label
				assert step.name in offered, label
				if step.name != 'tool_search' {
					// Only this explicit later model request selects a read.
					assert turn > 0 && step.result is json2.Null, label
					invoked << step.name
					reads++
					continue
				}
				calls++
				query := str_field(step.args, 'query')
				limit := discovery_arguments(step.args)!
				if 'limit' !in step.args { assert limit == default_limit, label }
				assert contracts.discovery_query(query.len, limit), label
				result := search(remaining, query, limit)!
				assert json2.encode(result) == json2.encode(step.result), label
				control := field(result.as_map(), 'control')
				if control is json2.Null {
					misses++
					continue
				}
				names := string_list(control.as_map(), 'addTools')
				assert names.len > 0 && names.len <= limit && names.all(it !in offered), label
				loaded += names.len
				selection = selection.load(names)
			}
			assert invoked == trace.invoked
		}
	}
	assert traces == 17 && offers == 71 && calls == 45
	assert misses == 11 && loaded == 104 && reads == 9
}
