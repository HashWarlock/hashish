module roomterminal

import hashish.internal.chord
import hashish.internal.model { field }
import json2

pub struct SurfaceSettings {
pub:
	mode       string = 'dark'
	light      ?string
	dark       ?string
	locale     string
	preferred  []string
	palette256 bool
}

pub struct SurfaceFrame {
pub:
	theme     string
	themes    []string
	names     map[string]string
	variables map[string]string
	locales   []string
	locale    string
	formats   string
	dir       string
	text      string
	terminal  string
	reports   []chord.MessageReport
}

fn (s SurfaceSettings) checked() !SurfaceSettings {
	surface_mode(s.mode)!
	if !chord.valid_theme_pick(chord.ThemePick{ light: s.light, dark: s.dark }) || s.preferred.len > 32 {
		return error('Invalid surface preferences')
	}
	if s.locale != '' { chord.canonical_locale(s.locale) or { return error('Invalid locale') } }
	for tag in s.preferred { chord.canonical_locale(tag) or { return error('Invalid locale') } }
	return SurfaceSettings{ ...s, preferred: s.preferred.clone() }
}

fn surface_data(data map[string]json2.Any) !map[string]json2.Any {
	if !chord.valid_message_data(data) { return error('Invalid surface message') }
	mut detached := data.clone()
	detached['params'] = field(data, 'params').as_array().clone()
	return detached
}

fn (f SurfaceFrame) detached() SurfaceFrame {
	return SurfaceFrame{
		...f
		themes:    f.themes.clone()
		names:     f.names.clone()
		variables: f.variables.clone()
		locales:   f.locales.clone()
		reports:   f.reports.clone()
	}
}

fn (assets &SurfaceAssets) render(settings SurfaceSettings, data map[string]json2.Any) !SurfaceFrame {
	mode := surface_mode(settings.mode)!
	pick := chord.ThemePick{ light: settings.light, dark: settings.dark }
	active := chord.active_theme(assets.themes, pick, mode)
	mut names := map[string]string{}
	for theme in assets.themes {
		if theme.mode == mode { names[theme.id] = theme.name }
	}
	lang := assets.messages.language(settings.locale, settings.preferred)!
	rendered := lang.render_data('', data)
	plain := snippet(rendered.text, 4096)!
	depth := if settings.palette256 {
		chord.ColorDepth.palette256
	} else {
		chord.ColorDepth.truecolor
	}
	return SurfaceFrame{
		theme:     active.id
		themes:    names.keys()
		names:     names
		variables: chord.theme_variables(active)
		locales:   assets.messages.locales.clone()
		locale:    lang.locale
		formats:   lang.formats
		dir:       lang.dir
		text:      plain
		terminal:  chord.terminal_theme(active, depth).fg('accent', plain)
		reports:   rendered.reports
	}
}
