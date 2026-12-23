module roomplugins

import json2

struct PreferenceFixtures {
	revision string
	requests []SwitchRequestCase
	outcomes []PreferenceChange
	starts   []PreferenceStart
}

struct SwitchRequestCase {
	names []string
	on    bool
}

struct PreferenceStart {
	stored   map[string]bool
	expected []int
}

// Compare the preview and its confirmed override map, including explicit
// values equal to defaults. The fixture indexes shared outcomes by request.
fn test_pinned_preference_transitions() ! {
	input := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-preferences.json').to_string()
	fixtures := json2.decode[PreferenceFixtures](input, strict: true)!
	catalog := bundled()!
	assert fixtures.revision == catalog.revision
	assert fixtures.starts.len == 21
	assert fixtures.requests.len == 16
	for i, start in fixtures.starts {
		assert start.expected.len == fixtures.requests.len
		for j, request in fixtures.requests {
			stored := start.stored.clone()
			label := 'start ${i}, request ${j}'
			expected := fixtures.outcomes[start.expected[j]]
			result := preference_transition(stored, request.names, request.on)!
			assert stored == start.stored, label
			assert result.also == expected.also, label
			assert result.switches == expected.switches, label
			if result.also.len > 0 {
				mut confirmed := request.names.clone()
				confirmed << result.also
				next := preference_transition(stored, confirmed, request.on)!
				assert next.also.len == 0, label
				assert next.switches == expected.switches, label
			}
		}
	}
}
