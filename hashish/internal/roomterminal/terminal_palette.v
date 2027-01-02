module roomterminal

// Pi terminals/color-levels.ts and terminal-palette.ts (MIT,
// docs/vroom/PI-LICENSE). Keep the order of the original family
// and level tables. Coefficients run from constant to fifth power.
import hashish.internal.contracts
import math

struct ColorFamily {
	name string
	hue  f64
	min  f64
	max  f64
	slot int
}

struct LightCurve {
	terms [6]f64
	low   f64
	high  f64
}

const color_families = [
	ColorFamily{'neutral', 231.49, 0.02, 0.08, 8},
	ColorFamily{'blue', 231.49, 0.1, 0.68, 4},
	ColorFamily{'green', 158.68, 0.1, 0.76, 2},
	ColorFamily{'red', 20, 0.1, 0.92, 1},
	ColorFamily{'yellow', 82.36, 0.5, 1, 3},
	ColorFamily{'violet', 295, 0.2, 0.6, 5},
	ColorFamily{'calamine', 202.43, 0.1, 0.74, 6},
]!

// Each level has the dark curve followed by the light one.
const light_curves = [
	// Panel
	LightCurve{[0.29131, -0.39746, 2.33185, -0.85524, -1.2076, 0.86276]!, 0, 0.979},
	LightCurve{[-3.74073, 27.94549, -78.44258, 112.6798, -79.60015, 22.11277]!, 0.348, 1},
	// Track
	LightCurve{[0.39028, -0.23015, 0.83573, 2.43829, -4.38292, 2.01582]!, 0, 0.946},
	LightCurve{[-5.24921, 38.37322, -107.28833, 152.10005, -106.17127, 29.18061]!, 0.368, 1},
	// Subtle
	LightCurve{[0.56762, -0.02475, -0.5383, 5.12628, -7.10931, 3.17324]!, 0, 0.848},
	LightCurve{[-232.85459, 1376.54473, -3249.11801, 3827.91186, -2248.29472, 526.55751]!, 0.657, 1},
	// Readable
	LightCurve{[0.66937, 0.04704, -1.06871, 6.43941, -8.9332, 4.17229]!, 0, 0.77},
	LightCurve{[-1554.52576, 8733.56817, -19604.93507, 21977.72696, -12300.99599, 2749.81288]!, 0.751, 1},
	// Emphasis
	LightCurve{[0.7303, 0.07695, -1.31626, 7.1681, -10.14436, 4.92846]!, 0, 0.712},
	LightCurve{[-4948.31942, 26870.91986, -58334.48399, 63280.17197, -34298.01053, 7430.30146]!, 0.811, 1},
	// Text on panel
	LightCurve{[0.86713, 0.05232, -0.89428, 4.79014, -5.5432, 1.75023]!, 0, 0.542},
	LightCurve{[-8570.89457, 43954.60805, -90084.00702, 92220.6791, -47152.15802, 9632.27113]!, 0.867, 1},
	// Text
	LightCurve{[0.89242, 0.02311, -0.44862, 2.34417, -0.06084, -2.63844]!, 0, 0.5},
	LightCurve{[-2004.67048, 6664.47299, -6060.70202, -1792.61209, 5133.82359, -1939.85583]!, 0.894, 1},
]!

const ansi_family = [0, 3, 2, 4, 1, 5, 6, 0, 0, 3, 2, 4, 1, 5, 6, 0]!
const ansi_dark = [1, 3, 3, 3, 3, 3, 3, 4, 2, 4, 4, 4, 4, 4, 4, 6]!
const ansi_light = [6, 3, 3, 3, 3, 3, 3, 2, 3, 4, 4, 4, 4, 4, 4, 1]!
const body_contrast = 4.5

pub struct TerminalPalette {
pub:
	scheme     string
	foreground int
	background int
	cursor     int
	selection  int
	ansi       []int
}

fn curve_at(index int, dark bool, surface f64) ?f64 {
	curve := light_curves[2 * index + int(!dark)]
	if surface < curve.low || surface > curve.high { return none }
	mut total := 0.0
	for i, k in curve.terms { total += k * math.pow(surface, f64(i)) }
	return total
}

fn level_at(index int, dark bool, surface f64, t f64) ?f64 {
	extreme := if dark { 1.0 } else { 0.0 }
	reached := curve_at(index, dark, surface) or {
		if t == 0 { return none }
		extreme
	}
	floor := curve_at(if dark { 3 } else { 2 }, dark, surface) or { extreme }
	distance := reached - surface
	reduced := if math.abs(distance) > math.abs(floor - surface) {
		distance - (distance - (floor - surface)) * math.min(t, 1.0)
	} else {
		distance
	}
	return surface + reduced * (1 - math.max(0.0, t - 1))
}

fn target_level(index int, dark bool, surface f64, t f64) ?f64 {
	value := level_at(index, dark, surface, t)?
	if value < 0 || value > 1 { return none }
	return value
}

fn family_weight(x f64) f64 {
	start := math.exp(-2)
	return (math.exp(-8 * (x - 0.5) * (x - 0.5)) - start) / (1 - start)
}

fn family_color(index int, l f64) int {
	f := color_families[index]
	value := hsl_lightness(l)
	return from_hsl(f.hue, f.min + (f.max - f.min) * family_weight(value), value)
}

fn luminance(rgb int) f64 {
	v := linear_light(rgb)
	return 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z
}

fn text_contrast(first int, second int) f64 {
	a, b := luminance(first), luminance(second)
	return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05)
}

fn page_dark(fg int, bg int) bool {
	white := text_contrast(0xffffff, bg)
	black := text_contrast(0, bg)
	diff := perceptual(fg).x - perceptual(bg).x
	return contracts.theme_dark(math.abs(diff) > 0.05, diff > 0, white >= body_contrast, black >= body_contrast, white >= black)
}

fn panel_color(light f64, bg f64, dark bool) int {
	extreme := if dark { 0xffffff } else { 0 }
	color := family_color(1, light)
	if text_contrast(extreme, color) >= body_contrast { return color }
	mut low, mut high := bg, light
	for _ in 0 .. 20 {
		mid := (low + high) / 2
		if text_contrast(extreme, family_color(1, mid)) >= body_contrast {
			low = mid
		} else {
			high = mid
		}
	}
	return family_color(1, low)
}

struct SolvedColors {
	selection  int
	text       int
	ansi       []int
	relaxation f64
}

fn solve_at(bg f64, dark bool, t f64) ?SolvedColors {
	panel := target_level(0, dark, bg, t)?
	selection := panel_color(panel, bg, dark)
	base := target_level(6, dark, bg, t)?
	selected := target_level(5, dark, perceptual(selection).x, t)?
	text := if dark { math.max(base, selected) } else { math.min(base, selected) }
	mut ansi := []int{cap: 16}
	for i, family in ansi_family {
		index := if dark { ansi_dark[i] } else { ansi_light[i] }
		value := target_level(index, dark, bg, t)?
		ansi << family_color(family, value)
	}
	return SolvedColors{selection, family_color(0, text), ansi, t}
}

fn solve_colors(bg int, dark bool) !SolvedColors {
	l := perceptual(bg).x
	if exact := solve_at(l, dark, 0) { return exact }
	mut low, mut high := 0.0, 2.0
	mut colors := solve_at(l, dark, high) or { return error(store_refused) }
	for _ in 0 .. 20 {
		mid := (low + high) / 2
		if next := solve_at(l, dark, mid) {
			high = mid
			colors = next
		} else {
			low = mid
		}
	}
	return colors
}

// The neutral family has a minimum saturation one quarter of its peak.
// Preserve the page hue without raising its chroma or saturation.
fn anchored_color(page int, light f64) int {
	src := color_source(page)
	anchor := 0.25 + 0.75 * family_weight(src.l)
	falloff := math.min(1.0, (0.25 + 0.75 * family_weight(light)) / anchor)
	raw := from_hsl(src.h, src.s * falloff, light)
	cap := src.chroma * falloff
	lab := perceptual(raw)
	if math.hypot(lab.y, lab.z) <= cap { return raw }
	return from_lch(lab.x, cap, src.h)
}

fn readable_on(color int, background int, selection int) bool {
	return text_contrast(color, background) >= body_contrast && text_contrast(color, selection) >= body_contrast
}

fn text_on(color int, background int, selection int, dark bool) int {
	if readable_on(color, background, selection) { return color }
	src := color_source(color)
	mut low := src.l
	mut high := if dark { 1.0 } else { 0.0 }
	extreme := from_hsl(src.h, src.s, high)
	if !readable_on(extreme, background, selection) { return extreme }
	for _ in 0 .. 20 {
		mid := (low + high) / 2
		if readable_on(from_hsl(src.h, src.s, mid), background, selection) {
			high = mid
		} else {
			low = mid
		}
	}
	return from_hsl(src.h, src.s, high)
}

fn page_target(bg int, colors SolvedColors, dark bool) ?f64 {
	a := target_level(4, dark, perceptual(bg).x, colors.relaxation)?
	b := target_level(4, dark, perceptual(colors.selection).x, colors.relaxation)?
	return if dark { math.max(a, b) } else { math.min(a, b) }
}

fn page_text(fg int, bg int, colors SolvedColors, dark bool) int {
	mut text := colors.text
	if required := page_target(bg, colors, dark) {
		page_l := perceptual(fg).x
		if (dark && page_l >= required) || (!dark && page_l <= required) { return fg }
		text = anchored_color(fg, hsl_lightness(required))
	}
	return text_on(text, bg, colors.selection, dark)
}

// This is also the direct comparison boundary for the pinned Pi solver.
fn page_palette(fg int, bg int) !TerminalPalette {
	if !contracts.theme_color(fg) || !contracts.theme_color(bg) { return error(store_refused) }
	dark := page_dark(fg, bg)
	colors := solve_colors(bg, dark)!
	text := page_text(fg, bg, colors, dark)
	return TerminalPalette{if dark { 'dark' } else { 'light' }, text, bg, text, colors.selection, colors.ansi}
}

// Pi can keep a page foreground based only on perceptual lightness.
// Check the actual RGB bytes on BOTH surfaces before using that choice.
pub fn terminal_palette(fg int, bg int) !TerminalPalette {
	raw := page_palette(fg, bg)!
	text := raw.foreground
	dark := raw.scheme == 'dark'
	extreme := if dark { 0xffffff } else { 0 }
	mode := contracts.theme_repair(text_contrast(text, bg) >= body_contrast,
		text_contrast(text, raw.selection) >= body_contrast, text_contrast(extreme, raw.selection) >= body_contrast)
	if mode == 0 { return raw }
	mut selection := raw.selection
	if mode == 2 {
		// At the readability boundary, move only the selection toward
		// the darker or lighter endpoint until the extreme can be used.
		src := color_source(selection)
		mut low := src.l
		mut high := if dark { 0.0 } else { 1.0 }
		for _ in 0 .. 20 {
			mid := (low + high) / 2
			if text_contrast(extreme, from_hsl(src.h, src.s, mid)) >= body_contrast {
				high = mid
			} else {
				low = mid
			}
		}
		selection = from_hsl(src.h, src.s, high)
	}
	result := text_on(text, bg, selection, dark)
	if !readable_on(result, bg, selection) { return error(store_refused) }
	return TerminalPalette{ ...raw, foreground: result, cursor: result, selection: selection }
}
