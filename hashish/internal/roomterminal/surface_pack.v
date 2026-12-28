module roomterminal

// The native host binds each compiled contribution to its registered build.
// A page can select an ID. It cannot install a handler, CSS or terminal code.
import hashish.internal.chord
import hashish.internal.model { valid_digest }
import json2

pub struct SurfacePack {
pub:
	plugin string
	build  string
mut:
	themes   []chord.Theme
	catalogs []chord.LocalCatalog
}

fn surface_name(value string) bool {
	return value.len in 1 .. 129 && value.bytes().all(it.is_digit() || (it >= `a` && it <= `z`)
		|| it in [`-`, `_`, `.`, `/`, `@`])
}

fn checked_colors(values map[string]string, terminal bool) !map[string]string {
	if values.len > 64 { return error('Too many color roles') }
	for role, color in values {
		if role.len !in 1 .. 65 || !role.bytes().all(it.is_alnum() || it in [`-`, `_`]) {
			return error('Invalid color role')
		}
		if terminal && color.len in 1 .. 4 && color.bytes().all(it.is_digit()) && color.int() < 256 {
			continue
		}
		if color.len != 7 || color[0] != `#` || !color[1..].bytes().all(it.is_hex_digit()) {
			return error('Invalid color')
		}
	}
	return values.clone()
}

fn surface_mode(mode string) !chord.ThemeMode {
	return match mode {
		'dark' { chord.ThemeMode.dark }
		'light' { chord.ThemeMode.light }
		else { return error('Invalid theme mode') }
	}
}

// Partial palettes inherit the built-in colors for this mode.
pub fn (mut pack SurfacePack) theme(id string, name string, mode string, colors map[string]string, web map[string]string, tui map[string]string) ! {
	if pack.themes.len >= 64 || !surface_name(id) || id in ['chord.dark', 'chord.light']
		|| name.len !in 1 .. 129 || snippet(name, 128)! != name {
		return error('Invalid theme')
	}
	kind := surface_mode(mode)!
	mut palette := chord.fallback_theme(kind).colors.clone()
	for role, color in checked_colors(colors, false)! {
		palette[role] = color
	}
	pack.themes << chord.Theme{
		id:     id
		name:   name
		mode:   kind
		colors: palette
		web:    checked_colors(web, false)!
		tui:    checked_colors(tui, true)!
	}
}

pub fn (mut pack SurfacePack) catalog(namespace string, locale string, patch bool, override bool, literals map[string]string, functions map[string]fn (string, []json2.Any) !string) ! {
	if pack.catalogs.len >= 256 || literals.len > 256 || functions.len > 256 {
		return error('Oversized surface pack')
	}
	mut handlers := map[string]chord.MessageFunction{}
	for key, handler in functions {
		handlers[key] = chord.MessageFunction(handler)
	}
	pack.catalogs << chord.LocalCatalog{
		plugin:    pack.plugin
		namespace: namespace
		locale:    locale
		patch:     patch
		override:  override
		messages:  literals.clone()
		functions: handlers
	}
}

struct SurfaceAssets {
	bindings map[string]string
	themes   []chord.Theme
	messages chord.TranslationIndex
}

// Compose the whole candidate before changing any open view. Preserve each
// plugin's catalog order since its first locale defines the message keys.
fn surface_assets(packs []SurfacePack) !SurfaceAssets {
	if packs.len > 64 { return error('Too many surface packs') }
	mut order := map[string]int{}
	for i, pack in packs {
		if !surface_name(pack.plugin) || !valid_digest(pack.build) || pack.plugin in order {
			return error('Invalid surface registration')
		}
		order[pack.plugin] = i
	}
	mut names := order.keys()
	names.sort()
	mut bindings := map[string]string{}
	mut themes := []chord.Theme{}
	mut ids := map[string]bool{}
	mut catalogs := []chord.LocalCatalog{}
	for plugin in names {
		pack := packs[order[plugin]]
		if themes.len + pack.themes.len > 128 || catalogs.len + pack.catalogs.len > 256 {
			return error('Oversized registry')
		}
		bindings[plugin] = pack.build
		for theme in pack.themes {
			if theme.id in ids { return error('Duplicate theme') }
			ids[theme.id] = true
			themes << theme
		}
		catalogs << pack.catalogs
	}
	index := chord.local_messages(catalogs)!
	if index.conflicts.len != 0 { return error('Conflicting surface catalogs') }
	return SurfaceAssets{ bindings: bindings, themes: themes, messages: index }
}
