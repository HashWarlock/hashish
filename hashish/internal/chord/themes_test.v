module chord

import crypto.sha256
import json2
import strings

struct ThemeReference {
	revision  string
	roles     []string
	themes    map[string]Theme
	active    []ThemeSelection
	variables []ThemeProperties
	terminal  []TerminalRole
	palette   ThemePalette
}

struct ThemeSelection {
	themes   []string
	pick     ThemePick
	mode     ThemeMode
	expected string
}

struct ThemeProperties {
	id       string
	expected map[string]string
}

struct TerminalRole {
	id       string
	role     string
	depth    string
	layer    ColorLayer
	expected string
}

struct ThemePalette {
	levels []u8
	count  int
	digest string
}

fn test_pinned_theme_decisions() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-themes.json').to_string()
	pi := json2.decode[ThemeReference](raw, strict: true)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.roles == base_roles
	assert fallback_theme(.light) == pi.themes['chord.light']
	assert fallback_theme(.dark) == pi.themes['chord.dark']
	assert pi.active.len == 24
	for i, row in pi.active {
		mut themes := []Theme{}
		for id in row.themes {
			themes << pi.themes[id] or { return error('Unknown theme ${id}') }
		}
		chosen := active_theme(themes, row.pick, row.mode)
		assert chosen == pi.themes[row.expected], 'Theme selection ${i}'
	}
	assert pi.variables.len == 9
	for row in pi.variables {
		assert theme_variables(pi.themes[row.id]) == row.expected, 'CSS variables for ${row.id}'
	}
	assert pi.terminal.len == 96
	for i, row in pi.terminal {
		assert row.depth in ['truecolor', '256']
		depth := if row.depth == 'truecolor' { ColorDepth.truecolor } else { ColorDepth.palette256 }
		actual := terminal_color(pi.themes[row.id], row.role, depth, row.layer)
		assert actual == row.expected, 'Terminal role ${i} (${row.id} ${row.role})'
	}
	check_theme_palette(pi.palette)
}

fn theme_sample(r u8, g u8, b u8) string {
	theme := Theme{
		colors: {
			'sample': '#' + [r, g, b].hex()
		}
	}
	return terminal_color(theme, 'sample', .palette256, .fg)
}

// Same order as scripts/vroom-themes-conformance.mjs. Digest complete
// parameter strings, including the last line feed, for a compact fixture.
fn check_theme_palette(palette ThemePalette) {
	mut out := strings.new_builder(palette.count * 9)
	mut count := 0
	for r in palette.levels {
		for g in palette.levels {
			for b in palette.levels {
				out.writeln(theme_sample(r, g, b))
				count++
			}
		}
	}
	for n in 0 .. 256 {
		out.writeln(theme_sample(u8(n), u8(n), u8(n)))
		count++
	}
	assert count == palette.count && count == 4352
	assert sha256.hexhash(out.str()) == palette.digest
}

fn test_theme_selection_keeps_order_and_distinguishes_null_from_empty() {
	first := Theme{ id: 'first', name: 'First' }
	empty := Theme{ name: 'Empty' }
	themes := [first, empty, Theme{ id: 'first', name: 'Duplicate' }]
	assert active_theme(themes, ThemePick{}, .light) == first
	assert active_theme(themes, ThemePick{ light: '' }, .light) == empty
	assert active_theme(themes, ThemePick{ light: 'first' }, .light) == first
}

fn test_invalid_terminal_values_cannot_supply_parameters() {
	for value in ['#0x1234', '#1234567', '#00aa0g', '1;2', '+1', ' 3', '0000', '256', '８', ''] {
		theme := Theme{
			colors: {
				'accent': '#010203'
			}
			tui:    {
				'accent': value
			}
		}
		assert terminal_color(theme, 'accent', .truecolor, .fg) == '39'
		assert terminal_color(theme, 'accent', .palette256, .bg) == '49'
	}
}
