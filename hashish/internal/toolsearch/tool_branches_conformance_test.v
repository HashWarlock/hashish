module toolsearch

import hashish.internal.model { field, string_list }
import json2

struct BranchFixture {
	revision string
	catalog  []Tool
	traces   []BranchTrace
}

struct BranchTrace {
	name  string
	steps []BranchStep
}

struct BranchStep {
	action   string
	room     string
	source   string
	entry    int
	input    int
	registry []string
	searches []BranchSearch
	offers   []BranchOffer
	answer   int
	saved    []string
}

struct BranchSearch {
	query   string
	limit   int
	request int
	entry   int
	result  json2.Any = json2.null
}

struct BranchOffer {
	offered   []string
	remaining []string
	added     []string
	removed   []string
	shown     []string
}

struct BranchPoint {
	selection Selection
	shown     []string
}

// The fixture host supplies branch history and models Pi's minimal system
// patches by name. Production code under test here is search and Selection.
// Session persistence, authorization and opt-in reuse need separate tests.
fn test_pinned_tool_load_boundaries() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/toolsearch/testdata/pi-tool-branches.json').to_string()
	fixture := json2.decode[BranchFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.traces.len == 6
	mut definitions := map[string]Tool{}
	for tool in fixture.catalog {
		assert tool.deferred
		definitions[tool.name] = tool
	}
	mut prompts, calls, misses, loaded := 0, 0, 0, 0
	mut offers, forks, resets, reordered := 0, 0, 0, 0
	for trace in fixture.traces {
		mut rooms := {
			'main': BranchPoint{}
		}
		mut history := map[int]BranchPoint{}
		for index, step in trace.steps {
			label := '${trace.name}, step ${index}, ${step.room}'
			if step.action == 'fork' {
				assert step.source in rooms && step.room !in rooms, label
				rooms[step.room] = history[step.entry]!
				forks++
			}
			point := rooms[step.room]!
			mut selection := point.selection
			mut shown := point.shown.clone()
			match step.action {
				'fork' {}
				'reset' {
					// A new baseline drops declarations from the old context.
					shown.clear()
					history[step.entry] = BranchPoint{ selection: selection }
					resets++
				}
				'prompt' {
					prompts++
					history[step.input] = point
					mut catalog := [Tool{ name: 'tool_search' }]
					for name in step.registry {
						catalog << definitions[name]!
					}
					assert step.offers.len == step.searches.len + 1, label
					for turn, expected in step.offers {
						offers++
						offered := selection.offered(catalog).map(it.name)
						remaining := selection.remaining(catalog)
						assert offered == expected.offered, label
						assert remaining.map(it.name) == expected.remaining, label
						// Reinstalled tools resolve in load order. Pi appends a
						// restored declaration to the transcript until reset.
						added := offered.filter(it !in shown)
						assert added == expected.added, label
						assert shown.filter(it !in offered) == expected.removed, label
						shown = shown.filter(it in offered)
						shown << added
						assert shown == expected.shown, label
						if shown != offered { reordered++ }
						if turn == step.searches.len { break }
						calls++
						call := step.searches[turn]
						// The result is committed before its control changes the agent.
						history[call.request] = BranchPoint{ selection: selection, shown: shown.clone() }
						history[call.entry] = history[call.request]!
						result := search(remaining, call.query, call.limit)!
						assert json2.encode(result) == json2.encode(call.result), label
						control := field(result.as_map(), 'control')
						if control is json2.Null {
							misses++
							continue
						}
						names := string_list(control.as_map(), 'addTools')
						loaded += names.len
						selection = selection.load(names)
					}
					history[step.answer] = BranchPoint{ selection: selection, shown: shown.clone() }
				}
				else { return error('Unknown action in ${label}') }
			}
			assert selection.add == step.saved, label
			rooms[step.room] = BranchPoint{ selection: selection, shown: shown.clone() }
		}
	}
	assert prompts == 32 && calls == 26 && misses == 7 && loaded == 20
	assert offers == 58 && forks == 11 && resets == 4 && reordered == 2
}
