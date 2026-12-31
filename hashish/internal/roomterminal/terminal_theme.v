module roomterminal

// Pi terminal-theme.ts, terminal-session.ts and running.ts (MIT,
// docs/vroom/PI-LICENSE). The browser resolves custom properties.
// All conversion, palette choice and authorization stay in V.
import hashish.internal.contracts
import math
import strconv

fn color_part(field string, whole f64) ?f64 {
	if field.len == 0 || field.len > 48 { return none }
	percent := field.ends_with('%')
	raw := if percent { field[..field.len - 1] } else { field }
	if raw.len == 0 || !raw.bytes().all(it.is_digit() || it in [45, 43, 46, 101, 69]) {
		return none
	}
	v := strconv.atof64(raw) or { return none }
	if !(v >= -1000000 && v <= 1000000) { return none }
	return if percent { v / 100 * whole } else { v }
}

fn computed_color(text string) ?int {
	if text.len > 512 || !text.ends_with(')') { return none }
	start := text.index('(') or { return none }
	kind := text[..start]
	body := text[start + 1..text.len - 1]
	parts := body.all_before('/').replace(',', ' ').fields()
	if kind == 'rgb' || kind == 'rgba' || kind == 'color' {
		srgb := kind == 'color'
		if srgb && (parts.len != 4 || parts[0] != 'srgb') { return none }
		if !srgb && parts.len != 3 && !(kind == 'rgba' && parts.len == 4) { return none }
		base := int(srgb)
		scale, whole := if srgb { 255.0, 1.0 } else { 1.0, 255.0 }
		r := color_byte(color_part(parts[base], whole)? * scale)
		g := color_byte(color_part(parts[base + 1], whole)? * scale)
		b := color_byte(color_part(parts[base + 2], whole)? * scale)
		return (r << 16) | (g << 8) | b
	}
	if parts.len != 3 || kind !in ['oklab', 'oklch'] { return none }
	l := color_part(parts[0], 1)?
	a := color_part(parts[1], 0.4)?
	if kind == 'oklab' {
		b := color_part(parts[2], 0.4)?
		return from_lch(l, math.hypot(a, b), polar_hue(a, b))
	}
	hue := if parts[2] == 'none' {
		0.0
	} else {
		color_part(parts[2].trim_string_right('deg'), 100)?
	}
	return from_lch(l, a, hue)
}

pub fn terminal_color(text string) int {
	if text.len > 512 { return 0 }
	return computed_color(text.trim_space()) or { 0 }
}

pub struct TerminalTheme {
pub:
	stream  string
	version i64
	palette TerminalPalette
}

// Page observations are scoped to this display, independent of the
// output sequence. A theme repaint never acknowledges machine output.
pub fn (d TerminalDisplay) theme(stream string, version i64, foreground string, background string) !TerminalTheme {
	mut state := d.state
	if !contracts.theme_accept(!state.stopped, state.stream == stream, state.theme_version, version)
		|| foreground.len > 512 || background.len > 512 {
		return error(store_refused)
	}
	palette := terminal_palette(terminal_color(foreground), terminal_color(background))!
	state.theme_version = version
	return TerminalTheme{stream, version, palette}
}

// Latest authorized page colors for the trusted headless emulator.
// Reinstall these when rebuilding the parser after a reconnect.
pub fn (p TerminalProgram) palette() !TerminalPalette {
	r := p.state
	if r.closed != 0 { return error(terminal_unavailable) }
	return terminal_palette(r.page_fg, r.page_bg)!
}

// The host supplies set_colors. It installs this palette in its emulator
// and reports whether the program enabled mode 2031. Only a current
// viewer with Use can change the machine palette or cause a notice.
pub fn (s TerminalViewer) set_page(fg int, bg int, set_colors fn (TerminalPalette) !bool) !bool {
	mut r := s.state
	mut v := s.view
	r.enter()!
	defer { r.leave() }
	if !r.check(mut v, false) {
		r.alone()
		return false
	}
	if r.ended || !v.use { return false }
	palette := terminal_palette(fg, bg)!
	page := text_contrast(palette.foreground, bg) >= body_contrast
	selection := text_contrast(palette.foreground, palette.selection) >= body_contrast
	if !contracts.theme_publish(r.check(mut v, false) && !r.ended, v.use,
		contracts.theme_color(fg) && contracts.theme_color(bg), page, selection) {
		return false
	}
	before := page_dark(r.page_fg, r.page_bg)
	watch := set_colors(palette)!
	r.page_fg, r.page_bg = fg, bg
	dark := palette.scheme == 'dark'
	allowed := r.check(mut v, false) && v.use
	notice := contracts.theme_notice(!r.ended && r.closed == 0, allowed, r.attached, watch, before != dark, dark)
	if !allowed {
		r.alone()
		return false
	}
	if notice != 0 {
		r.transmit(('\x1b[?997;' + notice.str() + 'n').bytes())!
	}
	return true
}
