module roomplugins

// Switch layers from Pi's pi-config.ts, plugin-policy.ts and plugin-switches.ts.
// See docs/vroom/PI-LICENSE. A file selects existing switches only. No
// execution, product, credential or network authority comes from it.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, unique_json_keys }
import hashish.internal.storage
import json2
import os

const invalid_device = 'Invalid Vroom device policy. Check plugins.required and plugins.deny.'
const invalid_switches = 'Invalid Vroom switch file. Check plugins.on and plugins.off.'

pub struct Device {
	required []string
	deny     []string
}

pub struct Policy {
	device Device
	locks  map[string]State
	issues []Issue
	waiting []string
}

struct Issue {
	at   string
	text string
}

// Launcher-selected locations only. An explicitly configured file that
// disappears is a read failure, never an implicit reset of that layer.
fn settings_file(path string) !string {
	if path == '' { return '{}' }
	if !os.is_abs_path(path) || path.contains('\x00') || os.is_link(os.dir(path)) {
		return error('Unsafe settings path')
	}
	return storage.read_local_bounded(os.dir(path), os.base(path), 65536)!
}

// Preserve token separation and quoted text when accepting Pi's JSON
// comments and trailing commas. Never relax strict decoding or key checks.
fn settings_json(text string) !map[string]json2.Any {
	if text.len > 65536 || !utf8.validate_str(text) { return error(invalid_switches) }
	mut data := text.bytes()
	mut quote := false
	mut previous := -1
	for i := 0; i < data.len; i++ {
		ch := data[i]
		if quote {
			if ch == `\\` { i++ } else if ch == `"` { quote = false }
			continue
		}
		if ch == `/` && i + 1 < data.len && data[i + 1] in [`/`, `*`] {
			block := data[i + 1] == `*`
			data[i], data[i + 1] = ` `, ` `
			i += 2
			for i < data.len {
				if !block && data[i] in [`\n`, `\r`] { break }
				if block && data[i] == `*` && i + 1 < data.len && data[i + 1] == `/` {
					data[i], data[i + 1] = ` `, ` `
					i++
					break
				}
				data[i] = ` `
				i++
			}
			if block && i >= data.len { return error(invalid_switches) }
			continue
		}
		if ch in [` `, `\t`, `\r`, `\n`] { continue }
		if ch == `"` { quote = true }
		if ch in [`]`, `}`] && previous >= 0 && data[previous] == `,` {
			// Disallow a comma as the only element of an array or object.
			mut j := previous - 1
			for j >= 0 && data[j] in [` `, `\t`, `\r`, `\n`] { j-- }
			if j < 0 || data[j] in [`[`, `{`, `,`] { return error(invalid_switches) }
			data[previous] = ` `
		}
		previous = i
	}
	raw := data.bytestr()
	if !discovery_json(raw, 65536, 12) { return error(invalid_switches) }
	obj := parse_json(raw)!
	if obj !is map[string]json2.Any || !unique_json_keys(raw, obj) || obj.as_map().len > 128 {
		return error(invalid_switches)
	}
	return obj.as_map()
}

fn settings_names(plugins map[string]json2.Any, key string) ![]string {
	if key !in plugins { return []string{} }
	raw := field(plugins, key)
	if raw !is []json2.Any || raw.as_array().len > 128 { return error(invalid_switches) }
	mut names := []string{}
	for item in raw.as_array() {
		if item !is string { return error(invalid_switches) }
		names << item.str()
	}
	return names
}

fn settings_section(data map[string]json2.Any) !map[string]json2.Any {
	if 'plugins' !in data { return map[string]json2.Any{} }
	section := field(data, 'plugins')
	if section !is map[string]json2.Any || section.as_map().len > 128 { return error(invalid_switches) }
	return section.as_map()
}

fn parse_device(text string) !Device {
	data := settings_json(text)!
	plugins := settings_section(data)!
	if data.keys().any(it != 'plugins') || plugins.keys().any(it !in ['required', 'deny']) {
		return error(invalid_device)
	}
	mut required := membership(settings_names(plugins, 'required')!).keys()
	mut deny := membership(settings_names(plugins, 'deny')!).keys()
	required.sort()
	deny.sort()
	catalog := bundled()!
	if !required.all(valid_plugin_name(it)) { return error(invalid_device) }
	for name in deny {
		if !contracts.policy_deny(valid_plugin_name(name), name in required,
			catalog.base.any(it.name == name), name == 'pi.backup') {
			return error(invalid_device)
		}
	}
	_, failures := required_states(index_plugins(catalog.plugins), Plan{
		base: catalog.base
		required: required
	}, membership(deny))
	if failures.len != 0 { return error(invalid_device) }
	return Device{required, deny}
}

pub fn device_policy(path string) !Device {
	text := settings_file(path) or { return error(invalid_device) }
	return parse_device(text) or { return error(invalid_device) }
}

pub fn (d Device) changes(other Device) (bool, bool) {
	return d.required != other.required, d.deny != other.deny
}

fn (d Device) compile(text string) !Policy {
	data := settings_json(text)!
	plugins := settings_section(data)!
	mut issues := []Issue{}
	for key, _ in data {
		if key != 'plugins' { issues << Issue{'/', 'unknown key, ignored'} }
	}
	for key, _ in plugins {
		if key in ['on', 'off'] { continue }
		if key in ['required', 'deny', 'ownFolder', 'allowSources'] {
			issues << Issue{'/plugins/' + key, 'only device policy may restrict'}
		} else {
			issues << Issue{'/plugins', 'unknown key, ignored'}
		}
	}
	on := settings_names(plugins, 'on')!
	off := settings_names(plugins, 'off')!
	catalog := bundled()!
	plan := Plan{base: catalog.base, required: d.required, deny: d.deny, file_on: on, file_off: off}
	result := preview(catalog.plugins, plan)
	if result.problems.len != 0 { return error(invalid_device) }
	mut locks := map[string]State{}
	for state in result.states {
		if state.source != 'default' { locks[state.name] = state }
	}
	reasons := ['', 'invalid plugin name', 'in both lists', 'unknown plugin', 'locked']
	known := index_plugins(catalog.plugins)
	mut waiting := []string{}
	for key, names in {'off': off, 'on': on} {
		for i, name in names {
			issue := contracts.policy_entry(valid_plugin_name(name), name in on && name in off,
				name in known, name in locks && locks[name].on != (key == 'on'))
			at := '/plugins/${key}/${i}'
			if issue == 3 {
				waiting << at
			} else if issue != 0 {
				issues << Issue{at, reasons[issue]}
			}
		}
	}
	return Policy{d, locks, issues, waiting}
}

pub fn (d Device) switches(path string) !Policy {
	text := settings_file(path) or { return error(invalid_switches) }
	return d.compile(text) or { return error(invalid_switches) }
}

pub fn (p Policy) rejected() int {
	return p.issues.len
}
