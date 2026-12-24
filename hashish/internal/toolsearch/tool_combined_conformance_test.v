module toolsearch

import hashish.internal.contracts
import hashish.internal.model { discovery_arguments, field, read_result_ids, sha, str_field, string_list }
import json2

struct CombinedFixture {
	revision string
	catalog  []Tool
	traces   []CombinedTrace
}

struct CombinedTrace {
	name    string
	initial []string
	prompts []CombinedPrompt
}

struct CombinedPrompt {
	registry []string
	limit    int
	steps    []CombinedStep
	offers   []CombinedOffer
	invoked  []string
	saved    []string
}

struct CombinedStep {
	name   string
	args   map[string]json2.Any
	id     string
	output string
	result json2.Any = json2.null
}

struct CombinedOffer {
	offered   []string
	remaining []string
	shown     []string
	removed   []string
	added     []string
}

// The fixture supplies each authorized registry and the names initially
// saved on the branch. Compare every tool offer, including Pi's system
// patches, then pass each prefix through Vroom's read-history validator.
// The signed-in tests separately cover real broker decisions and grants.
fn test_pinned_combined_catalog_offers_and_history() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/toolsearch/testdata/pi-tool-combined.json').to_string()
	fixture := json2.decode[CombinedFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.traces.len == 5
	mut definitions := map[string]Tool{}
	for tool in fixture.catalog {
		assert tool.deferred
		definitions[tool.name] = tool
	}
	mut prompts, offers, searches, misses, loaded := 0, 0, 0, 0, 0
	mut reads, saved_reads, first_reads, dormant, reordered := 0, 0, 0, 0, 0
	for trace in fixture.traces {
		mut selection := Selection{ add: trace.initial }
		mut shown := []string{}
		for index, prompt in trace.prompts {
			prompts++
			mut catalog := [Tool{ name: 'tool_search' }]
			for name in prompt.registry {
				catalog << definitions[name]!
			}
			initial := selection.offered(catalog).map(it.name)
			assert initial.len > 1
			if initial.len - 1 < selection.add.len { dormant++ }
			assert contracts.discovery_allowed(true, true, true, prompt.limit, prompt.registry.len)
			assert prompt.offers.len == prompt.steps.len + 1
			mut packet := {
				'toolSearchDigest': json2.Any(sha(trace.name))
				'initialToolCount': initial.len - 1
				'toolCallLimit':    prompt.limit
			}
			mut history := []json2.Any{}
			mut ids := []string{}
			mut invoked := []string{}
			for turn, expected in prompt.offers {
				offers++
				label := '${trace.name}, prompt ${index}, turn ${turn}'
				offered := selection.offered(catalog).map(it.name)
				remaining := selection.remaining(catalog)
				assert offered == expected.offered, label
				assert remaining.map(it.name) == expected.remaining, label
				added := offered.filter(it !in shown)
				assert added == expected.added, label
				assert shown.filter(it !in offered) == expected.removed, label
				shown = shown.filter(it in offered)
				shown << added
				assert shown == expected.shown, label
				if shown != offered { reordered++ }
				packet['modelTools'] = offered.map(json2.Any({'name': json2.Any(it)}))
				if history.len > 0 { packet['toolResults'] = history }
				assert read_result_ids(packet, prompt.limit)! == ids, label
				if turn == prompt.steps.len { break }
				step := prompt.steps[turn]
				assert contracts.read_slot(prompt.limit, turn, false), label
				assert step.name in offered && step.name in shown, label
				history << json2.Any({
					'id':        json2.Any(step.id)
					'name':      step.name
					'arguments': json2.encode(step.args)
					'output':    step.output
				})
				ids << step.id
				if step.name != 'tool_search' {
					reads++
					if step.name in initial { saved_reads++ }
					if turn == 0 { first_reads++ }
					assert step.output == step.name + ' ran' && step.result is json2.Null, label
					invoked << step.name
					continue
				}
				searches++
				result := search(remaining, str_field(step.args, 'query'), discovery_arguments(step.args)!)!
				assert json2.encode(result) == json2.encode(step.result), label
				assert str_field(field(result.as_map(), 'output').as_array()[0].as_map(), 'text') == step.output, label
				control := field(result.as_map(), 'control')
				if control is json2.Null {
					misses++
					continue
				}
				names := string_list(control.as_map(), 'addTools')
				assert names.len > 0 && names.all(it !in offered), label
				selection = selection.load(names)
				loaded += names.len
			}
			assert selection.add == prompt.saved, trace.name
			assert invoked == prompt.invoked, trace.name
		}
	}
	assert prompts == 13 && offers == 50 && searches == 18 && misses == 11 && loaded == 9
	assert reads == 19 && saved_reads == 13 && first_reads == 9 && dormant == 1 && reordered == 4
}
