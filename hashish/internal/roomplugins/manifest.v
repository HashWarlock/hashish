module roomplugins

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, str_field }
import json2
import unicode

// Only a valid name survives an otherwise refused manifest. Diagnostic
// codes never contain text supplied by a plugin.
struct Manifest {
	name        string
	version     string
	title       string
	description string
	icon        string
	requires    []string
	default_on  bool
	warnings    []string
	problem     string
}

const plugin_file_bytes = 16_384

// Material names exposed by the pinned Roam /v1/web module.
const plugin_icons = [
	'add',
	'apps',
	'archive',
	'arrow_back',
	'arrow_downward',
	'arrow_upward',
	'auto_awesome',
	'bolt',
	'build',
	'calendar_month',
	'call_split',
	'chat_bubble',
	'check',
	'chevron_left',
	'chevron_right',
	'close',
	'close_small',
	'cloud',
	'cloud_off',
	'cloud_sync',
	'code',
	'compress',
	'computer',
	'data_object',
	'delete',
	'description',
	'dock_to_right',
	'download',
	'draft',
	'draw',
	'edit',
	'edit_square',
	'error',
	'expand_less',
	'expand_more',
	'folder',
	'folder_open',
	'forum',
	'group',
	'history',
	'home',
	'how_to_vote',
	'image',
	'inbox',
	'info',
	'ink_eraser',
	'keep',
	'keep_off',
	'keyboard_arrow_down',
	'keyboard_command_key',
	'keyboard',
	'key',
	'lan',
	'layers',
	'link',
	'lock',
	'logout',
	'memory',
	'menu_book',
	'menu',
	'monitoring',
	'more_horiz',
	'move_up',
	'neurology',
	'open_in_full',
	'open_in_new',
	'person_add',
	'person',
	'person_remove',
	'plug_connect',
	'policy',
	'public',
	'published_with_changes',
	'redo',
	'refresh',
	'reply',
	'restart_alt',
	'search',
	'settings_ethernet',
	'settings',
	'shapes',
	'smart_toy',
	'steps',
	'stop_circle',
	'subdirectory_arrow_right',
	'task_alt',
	'terminal',
	'title',
	'unarchive',
	'undo',
	'upload_file',
	'view_agenda',
	'view_column_2',
	'visibility',
	'visibility_off',
	'warning',
]

fn reserved_name(name string) bool {
	return name.all_before('.') in ['pi', 'earendil']
}

// A declaration belongs to its plugin and appends one kebab-case part.
pub fn plugin_member(plugin string, short string) !string {
	if !valid_plugin_name(plugin) || short == '' || short.contains('.') || !dotted_identifier(short)
		|| plugin.len + short.len + 1 > 256 {
		return error('invalid/pluginMember')
	}
	return plugin + '.' + short
}

fn valid_plugin_name(name string) bool {
	if name.len == 0 || name.len > 128 || name == 'pi' || name.all_before('.') == 'mcp' {
		return false
	}
	return dotted_identifier(name)
}

fn dotted_identifier(name string) bool {
	// Each dot starts a new part with a letter. A hyphen separates
	// words within that part, so a digit can follow it.
	mut previous := u8(`.`)
	for c in name {
		match c {
			`a`...`z` {}
			`0`...`9` {
				if previous == `.` { return false }
			}
			`-`, `.` {
				if previous in [`-`, `.`] { return false }
			}
			else { return false }
		}
		previous = c
	}
	return previous !in [`-`, `.`]
}

// ECMAScript trim and the maker's whitespace rule include the BOM and
// exclude NEXT LINE, unlike Unicode White_Space.
fn plugin_space(c rune) bool {
	return c == 0xfeff || (c != 0x85 && unicode.is_space(c))
}

fn bounded_manifest_text(text string, limit int) bool {
	if !utf8.validate_str(text) { return false }
	points := text.runes()
	return contracts.plugin_text(points.len, limit, points.any(!plugin_space(it)))
}

// Check size and nesting before invoking the recursive
// decoder. Raw control bytes inside a string are invalid even when json2
// would accept them. Leave grammar and escape decoding to strict json2.
fn discovery_json(text string, bytes int, levels int) bool {
	if text.len > bytes || !utf8.validate_str(text) { return false }
	mut quoted := false
	mut depth := 0
	mut escaped := false
	for c in text {
		if c < 32 && (quoted || c !in [`\t`, `\n`, `\r`]) { return false }
		if escaped {
			escaped = false
		} else if c == `"` {
			quoted = !quoted
		} else if quoted {
			escaped = c == `\\`
		} else if c in [`[`, `{`] {
			depth++
			if depth > levels { return false }
		} else if c in [`]`, `}`] {
			depth--
			if depth < 0 { return false }
		}
	}
	return !quoted && depth == 0
}

fn manifest_requires(fields map[string]json2.Any) ?[]string {
	if 'requires' !in fields { return []string{} }
	items := field(fields, 'requires')
	if items !is []json2.Any { return none }
	mut seen := map[string]bool{}
	mut names := []string{}
	for item in items.as_array() {
		if item !is string { return none }
		name := item.str()
		if !valid_plugin_name(name) || name in seen { return none }
		seen[name] = true
		names << name
	}
	return names
}

// read_manifest applies the pinned field checks in their specified order.
// Provenance is supplied by the caller and cannot be set by the manifest.
fn read_manifest(text string, shipped bool) Manifest {
	if !discovery_json(text, plugin_file_bytes, 64) { return Manifest{ problem: 'json' } }
	value := parse_json(text) or { return Manifest{ problem: 'json' } }
	if value !is map[string]json2.Any { return Manifest{ problem: 'object' } }
	fields := value.as_map()
	name := str_field(fields, 'name')
	if !valid_plugin_name(name) { return Manifest{ problem: 'name' } }

	mut warnings := []string{}
	version := if shipped { '1.11.0' } else { str_field(fields, 'version') }
	if shipped && 'version' in fields {
		warnings << 'version'
	} else if !shipped && !bounded_manifest_text(version, 256) {
		return Manifest{ name: name, problem: 'version' }
	}
	title := str_field(fields, 'title')
	if !bounded_manifest_text(title, 200) { return Manifest{ name: name, problem: 'title' } }
	description := str_field(fields, 'description')
	if !bounded_manifest_text(description, 600) {
		return Manifest{ name: name, problem: 'description' }
	}
	mut icon := ''
	if 'icon' in fields {
		if field(fields, 'icon') !is string { return Manifest{ name: name, problem: 'icon' } }
		requested := str_field(fields, 'icon')
		if requested in plugin_icons {
			icon = requested
		} else {
			warnings << 'icon'
		}
	}
	requires := manifest_requires(fields) or { return Manifest{ name: name, problem: 'requires' } }
	fallback := if 'default' in fields { str_field(fields, 'default') } else { 'on' }
	if fallback !in ['on', 'off'] { return Manifest{ name: name, problem: 'default' } }
	for key, _ in fields {
		if key !in [r'$schema', 'name', 'version', 'title', 'description', 'icon', 'requires',
			'default'] {
			warnings << 'unknown'
		}
	}
	if r'$schema' in fields && field(fields, r'$schema') !is string {
		warnings << 'schema'
	}
	return Manifest{
		name:        name
		version:     version
		title:       title
		description: description
		icon:        icon
		requires:    requires
		default_on:  fallback == 'on'
		warnings:    warnings
	}
}
