module chord

// Decision functions from Pi packages/chord/src/surfaces/themes.ts.
// See docs/vroom/PI-LICENSE and docs/vroom/themes.md.
import encoding.hex

pub const base_roles = ['accent', 'bg', 'fg', 'muted', 'error', 'warning', 'success']

pub enum ThemeMode {
	light
	dark
}

pub struct Theme {
pub:
	id     string
	name   string
	mode   ThemeMode
	colors map[string]string
	web    map[string]string
	tui    map[string]string
}

pub struct ThemePick {
pub:
	light ?string
	dark  ?string
}

pub enum ColorDepth {
	truecolor
	palette256
}

pub enum ColorLayer {
	fg
	bg
}

pub fn fallback_theme(mode ThemeMode) Theme {
	if mode == .dark {
		return Theme{
			id:     'chord.dark'
			name:   'Dark'
			mode:   .dark
			colors: {
				'accent':  '#4c9aff'
				'bg':      '#16181d'
				'fg':      '#e6e6e6'
				'muted':   '#8a8f98'
				'error':   '#ff6b6b'
				'warning': '#f0b429'
				'success': '#3ecf8e'
			}
		}
	}
	return Theme{
		id:     'chord.light'
		name:   'Light'
		mode:   .light
		colors: {
			'accent':  '#0b62d6'
			'bg':      '#ffffff'
			'fg':      '#1c1e21'
			'muted':   '#6b7280'
			'error':   '#c62828'
			'warning': '#b26a00'
			'success': '#1b7f4b'
		}
	}
}

// Preserve contribution order. A missing choice differs from an empty ID.
pub fn active_theme(themes []Theme, pick ThemePick, mode ThemeMode) Theme {
	wanted := if mode == .dark { pick.dark } else { pick.light }
	mut first := -1
	for i, theme in themes {
		if theme.mode != mode { continue }
		if first < 0 { first = i }
		if id := wanted {
			if theme.id == id { return theme }
		}
	}
	if first >= 0 { return themes[first] }
	return fallback_theme(mode)
}

// Values are opaque data. Only the caller can authorize their use in CSS.
pub fn theme_variables(theme Theme) map[string]string {
	mut variables := map[string]string{}
	for role, color in theme.colors {
		variables['--' + role] = color
	}
	for name, value in theme.web {
		variables['--' + name] = value
	}
	return variables
}

const theme_cube = [0, 95, 135, 175, 215, 255]

fn theme_distance(a int, b int) int {
	return (a - b) * (a - b)
}

// The lower cube level wins a tie between two component values. A tie
// between the nearest cube color and the grey ramp goes to the cube.
fn nearest_theme_color(rgb []u8) int {
	mut cube := 0
	mut cube_cost := 0
	mut grey_cost := 0
	// round(((r + g + b) / 3 - 8) / 10), clamped to the 24 greys.
	sum := int(rgb[0]) + int(rgb[1]) + int(rgb[2])
	grey := int_min(23, int_max(0, (sum - 9) / 30))
	for component in rgb {
		mut best := 0
		for i in 1 .. theme_cube.len {
			if theme_distance(component, theme_cube[i]) < theme_distance(component, theme_cube[best]) {
				best = i
			}
		}
		cube = 6 * cube + best
		cube_cost += theme_distance(component, theme_cube[best])
		grey_cost += theme_distance(component, 8 + 10 * grey)
	}
	if grey_cost < cube_cost { return 232 + grey }
	return 16 + cube
}

// Return only numeric SGR parameters. An explicitly invalid override
// requests the terminal default, even if a valid color exists below it.
pub fn terminal_color(theme Theme, role string, depth ColorDepth, layer ColorLayer) string {
	color := theme.tui[role] or { theme.colors[role] or { fallback_theme(theme.mode).colors[role] } }
	base := if layer == .fg { '38' } else { '48' }
	reset := if layer == .fg { '39' } else { '49' }
	if color.len > 0 && color.len <= 3 && color.bytes().all(it >= `0` && it <= `9`)
		&& color.int() < 256 {
		return '${base};5;${color}'
	}
	if color.len != 7 || color[0] != `#` { return reset }
	rgb := hex.decode(color[1..]) or { return reset }
	// The general hex decoder also accepts a 0x prefix.
	if rgb.len != 3 { return reset }
	if depth == .truecolor { return '${base};2;${rgb[0]};${rgb[1]};${rgb[2]}' }
	return '${base};5;${nearest_theme_color(rgb)}'
}
