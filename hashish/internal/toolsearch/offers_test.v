module toolsearch

import json2

struct OfferSamples {
	revision   string
	registries [][]Tool
	steps      []OfferStep
	traces     []OfferTrace
}

struct OfferStep {
	registry int
	load     []string
}

struct OfferTrace {
	initial  Selection
	expected []OfferSnapshot
}

struct OfferSnapshot {
	selection Selection
	offered   []string
	remaining []string
}

// Replay the same registry changes through explicit and additive filters.
// The current registry alone supplies declarations, even for a name that
// disappears after loading and later returns in a new position.
fn test_pinned_model_tool_offers() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/toolsearch/testdata/pi-tool-offers.json').to_string()
	f := json2.decode[OfferSamples](raw, strict: true)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.registries.len == 5
	assert f.traces.len == 12
	assert f.steps.len == 6
	mut updates := 0
	mut offers := 0
	for i, trace in f.traces {
		mut current := trace.initial
		assert trace.expected.len == f.steps.len
		for j, step in f.steps {
			label := 'filter ${i}, step ${j}'
			snapshot := trace.expected[j]
			if step.load.len != 0 {
				previous := json2.encode(current)
				next := current.load(step.load)
				assert json2.encode(current) == previous, label
				current = next
				updates++
			}
			catalog := f.registries[step.registry]
			assert current == snapshot.selection, label
			assert current.offered(catalog).map(it.name) == snapshot.offered, label
			assert current.remaining(catalog).map(it.name) == snapshot.remaining, label
			offers++
		}
	}
	assert updates == 48 && offers == 72
}
