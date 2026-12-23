module roomterminal

import encoding.hex
import json2

struct NavigationFixture {
	revision  string
	aliases   []NavigationAlias
	sequences []NavigationSequence
	cases     []NavigationStep
}

struct NavigationAlias {
	key      string
	expected string
}

struct NavigationSequence {
	input    string
	expected string
}

struct NavigationStep {
	count    int
	height   int
	index    int
	input    string
	expected Navigation
}

fn test_replay_roam_keys_and_pi_picker() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/roomterminal/testdata/pi-navigation.json').to_string()
	fixture := json2.decode[NavigationFixture](raw, strict: true)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.aliases.len == 18
	for item in fixture.aliases {
		assert navigation_key(item.key) == item.expected, item.key
	}
	assert fixture.sequences.len == 21
	for seq in fixture.sequences {
		key := hex.decode(seq.input)!.bytestr()
		assert navigation_key(key) == seq.expected, seq.input
	}
	assert fixture.cases.len == 399
	for i, step in fixture.cases {
		key := hex.decode(step.input)!.bytestr()
		got := navigate(key, step.index, step.count, step.height)
		assert got == step.expected, 'Pi picker case ' + i.str()
	}
}

fn test_browser_and_terminal_names_and_direct_jumps() {
	assert navigate('ArrowUp', 0, 10, 5).index == 9
	assert navigate('ArrowDown', 9, 10, 5).index == 0
	assert navigate('pageUp', 4, 10, 5).index == 0
	assert navigate('pageDown', 7, 10, 5).index == 9
	assert navigate('home', 7, 10, 5) == Navigation{0, 0, 5, false, false}
	assert navigate('end', 3, 10, 5) == Navigation{9, 5, 10, false, false}
	assert navigate('enter', 6, 10, 4) == Navigation{6, 4, 8, true, false}
	assert navigate('enter', 6, 0, 4) == Navigation{}
	assert navigate('escape', 0, 0, 1).back
	assert navigate('ctrl+c', 2, 5, 3) == Navigation{2, 1, 4, false, true}
	for key in ['', 'c', 'C-Enter', 'M-Up', 'S-Down', 'ctrl+enter', '\x1b[', 'x\n', '\x1b[B\r'] {
		assert navigate(key, 4, 9, 4) == Navigation{4, 2, 6, false, false}
	}
}

fn test_navigation_window_stays_bounded_for_resizes_and_extreme_indices() {
	assert navigate('pagedown', max_int - 3, max_int, max_int).index == max_int - 1
	assert navigate('pageup', max_int, max_int, max_int).index == 0
	assert navigate('down', max_int, max_int, 0).index == 0
	assert navigate('up', min_int, max_int, min_int).index == max_int - 1
	for count in [min_int, -1, 0, 1, 2, 7, 20, max_int] {
		for height in [min_int, -1, 0, 1, 2, 3, 8, 20, max_int] {
			for cursor in [min_int, -1, 0, 1, 6, 10, 20, max_int - 2, max_int] {
				for key in ['', 'up', 'down', 'pageup', 'pagedown', 'home', 'end', 'enter', 'escape',
					'ctrl+c'] {
					result := navigate(key, cursor, count, height)
					assert result.back == (key in ['escape', 'ctrl+c'])
					assert result.activate == (key == 'enter' && count > 0)
					if count <= 0 {
						assert result.start == 0 && result.end == 0 && result.index == 0
						continue
					}
					assert result.start >= 0 && result.start <= result.index
					assert result.index < result.end && result.end <= count
					rows := if height < 1 { 1 } else { height }
					visible := if count < rows { count } else { rows }
					assert result.end - result.start == visible
					assert navigate('', result.index, count, height).start == result.start
				}
			}
		}
	}
}
