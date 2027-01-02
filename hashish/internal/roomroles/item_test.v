module roomroles

import json2

struct ItemRoles {
	revision string
	examples []ItemExample
	grid     string
}

struct ItemExample {
	name     string
	walk     []Step
	rows     []Grant
	expected Answer
}

fn test_item_roles_match_pi() ! {
	ref := json2.decode[ItemRoles]($embed_file('testdata/pi-thing-rung.json').to_string(),
		strict: true
	)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.examples.len == 24 && ref.grid.len == 3456 * 4
	for sample in ref.examples {
		actual := decide_item('Kim', ['G'], sample.walk, sample.rows, 'N', 'P')!
		assert actual == sample.expected, sample.name
	}
	mut i := 0
	for through in ['P', 'S'] {
		for party in ['Kim', 'G'] {
			for mask in 0 .. 4 {
				mut walk := []Step{}
				if through == 'S' { walk << Step{'S', mask & 2 != 0} }
				walk << Step{'P', mask & 1 != 0}
				walk << Step{ at: 'Pi' }
				for code in 0 .. 216 {
					mut r := code
					mut grants := []Grant{}
					for at in ['N', 'P', 'S'] {
						level := r % 6
						r /= 6
						if level == 0 { continue }
						who := if at == 'N' { party } else { 'Kim' }
						grants << Grant{at, who, ranks[level - 1], [at], false}
					}
					actual := decide_item('Kim', ['G'], walk, grants, 'N', 'P')!
					at := if actual.at == '' { '-' } else { actual.at }
					who := if actual.party == '' { '-' } else { actual.party[..1] }
					tags := ['', 'N', 'P', 'PN', 'NP'].index(actual.extras.join(''))
					encoded := ranks.index(actual.role).str() + at + who + tags.str()
					assert encoded == ref.grid[i..i + 4], 'opening ${through}, party ${party}, privacy ${mask}, grants ${code}'
					i += 4
				}
			}
		}
	}
	assert i == ref.grid.len
	println('Item roles | 24 original examples and 3456 generated answers matched including provenance and extras')
}

fn test_item_paths_must_reach_home_and_have_no_cycles() ! {
	for walk in [[Step{ at: 'S' }], [Step{ at: 'N' }, Step{ at: 'P' }],
		[Step{ at: 'S' }, Step{ at: 'P' }, Step{ at: 'S' }]] {
		if _ := decide_item('Kim', [], walk, [], 'N', 'P') {
			assert false
		}
	}
	mut deepest := []Step{}
	for i in 0 .. 129 { deepest << Step{ at: i.str() } }
	grants := [Grant{ at: '128', party: 'G', role: 'editor' }]
	assert decide_item('Kim', ['G'], deepest, grants, 'N', '0')!.role == 'editor'
	deepest << Step{ at: 'extra' }
	if _ := decide_item('Kim', ['G'], deepest, grants, 'N', '0') {
		assert false
	}
}
