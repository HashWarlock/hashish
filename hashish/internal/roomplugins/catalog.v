module roomplugins

import hashish.internal.model { field, parse_json, str_field, strings_any }
import hashish.internal.storage
import json2

struct Catalog {
	revision string
	base     []Base
	plugins  []Plugin
	local    bool
}

fn bundled() !Catalog {
	source := $embed_file('@VMODROOT/hashish/internal/roomplugins/catalog.json').to_string()
	return json2.decode[Catalog](source, strict: true)!
}

// This command accepts only bundled-name syntax. A well-formed unknown
// proposal goes to the planner so a refusal identifies the missing plugin.
fn bundled_name(value string) bool {
	return value.len > 3 && value.len <= 64 && value.starts_with('pi.')
		&& value[3..].bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it == `-`)
}

fn plan_name(name string, local bool) bool {
	return if local { valid_plugin_name(name) } else { bundled_name(name) }
}

fn read_names(input map[string]json2.Any, key string, local bool) ![]string {
	if key !in input { return []string{} }
	value := field(input, key)
	if value !is []json2.Any || value.as_array().len > 128 {
		return error('Expected up to 128 plugin names in ' + key)
	}
	mut names := []string{}
	for item in value.as_array() {
		if item !is string || !plan_name(item.str(), local) {
			return error('Invalid plugin name in ' + key)
		}
		names << item.str()
	}
	return names
}

fn read_plan(text string, catalog Catalog) !Plan {
	if text.len > 65536 { return error('Plugin plan exceeds 64 KiB') }
	if !discovery_json(text, 65536, 2) { return error('Invalid plugin plan JSON') }
	raw := parse_json(text) or { return error('Invalid plugin plan JSON') }
	if raw !is map[string]json2.Any { return error('Expected a plugin plan object') }
	input := raw.as_map()
	for key, _ in input {
		if key !in ['plugins', 'on', 'others', 'required', 'deny', 'fileOn', 'fileOff', 'switches'] {
			return error('Unknown plugin plan field')
		}
	}
	targets := read_names(input, 'plugins', catalog.local)!
	if 'plugins' in input {
		if targets.len == 0 || field(input, 'on') !is bool {
			return error('Expected plugins and a boolean on value')
		}
	} else if 'on' in input || 'others' in input {
		return error('Specify the plugins to switch')
	}
	if 'others' in input && str_field(input, 'others') !in ['ask', 'leave'] {
		return error('Expected others to be ask or leave')
	}
	mut switches := map[string]bool{}
	if 'switches' in input {
		app := field(input, 'switches')
		if app !is map[string]json2.Any || app.as_map().len > 128 {
			return error('Expected a map of up to 128 plugin switches')
		}
		for name, value in app.as_map() {
			if !plan_name(name, catalog.local) || value !is bool {
				return error('Expected a plugin name and a boolean switch')
			}
			switches[name] = value.bool()
		}
	}
	// Every accepted string is an identifier or a fixed option without
	// colons. There are exactly two possible objects, the plan and its
	// switch map. Count members before duplicate keys can be hidden by
	// json2's last-value-wins decoding, including escaped duplicate keys.
	if text.count(':') != input.len + switches.len {
		return error('Duplicate or unexpected plugin plan field')
	}
	deny := read_names(input, 'deny', catalog.local)!
	file_on := read_names(input, 'fileOn', catalog.local)!
	file_off := read_names(input, 'fileOff', catalog.local)!
	// Treat a policy typo as invalid instead of silently dropping it.
	known := membership(catalog.plugins.map(it.name))
	for list in [deny, file_on, file_off, switches.keys()] {
		if list.any(it !in known) { return error('Unknown plugin in switch policy') }
	}
	return Plan{
		base:     catalog.base
		required: read_names(input, 'required', catalog.local)!
		deny:     deny
		file_on:  file_on
		file_off: file_off
		switches: switches
		plugins:  targets
		on:       field(input, 'on').bool()
		leave:    str_field(input, 'others') == 'leave'
	}
}

fn plan_file(root string, path string, catalog Catalog) !Plan {
	if path == '' { return read_plan('{}', catalog)! }
	text := storage.read_local_bounded(root, path, 65536) or {
		return error('Expected a readable, unlinked local plugin plan')
	}
	return read_plan(text, catalog)!
}

// No room, principal, launcher or broker state participates in this command.
pub fn report(root string, path string) !json2.Any {
	catalog := bundled()!
	plan := plan_file(root, path, catalog)!
	return report_plan(catalog, plan, preview(catalog.plugins, plan))
}

fn report_plan(catalog Catalog, plan Plan, result Preview) map[string]json2.Any {
	mut states := []json2.Any{}
	for i, state in result.states {
		manifest := catalog.plugins[i]
		mut row := {
			'name':      json2.Any(state.name)
			'on':        json2.Any(state.on)
			'source':    json2.Any(state.source)
			'facets':    json2.Any(strings_any(manifest.facets))
			'requires':  json2.Any(strings_any(manifest.requires))
			'testFiles': json2.Any(manifest.tests)
		}
		if catalog.local {
			row['origin'] = if manifest.layer == '' { 'shipped' } else { manifest.layer }
			if manifest.layer != '' { row.delete('testFiles') }
		}
		if state.parent != '' {
			row['parent'] = state.parent
			row['seed'] = state.seed
		}
		states << json2.Any(row)
	}
	mut failures := []json2.Any{}
	for p in result.problems {
		failures << json2.Any({
			'kind':    json2.Any(p.kind)
			'plugin':  json2.Any(p.plugin)
			'through': json2.Any(strings_any(p.through))
			'reason':  json2.Any(p.reason)
		})
	}
	status := if failures.len > 0 {
		'refused'
	} else if result.also.len > 0 {
		'needsCompanions'
	} else if plan.leave {
		'namedOnly'
	} else if plan.plugins.len > 0 {
		'consistent'
	} else {
		'inventory'
	}
	mut output := {
		'mode':     json2.Any('referencePreview')
		'applied':  json2.Any(false)
		'revision': json2.Any(catalog.revision)
		'status':   json2.Any(status)
		'states':   json2.Any(states)
		'also':     json2.Any(strings_any(result.also))
		'problems': json2.Any(failures)
	}
	if plan.plugins.len > 0 {
		output['plugins'] = strings_any(plan.plugins)
		output['on'] = plan.on
		output['others'] = if plan.leave { 'leave' } else { 'ask' }
	}
	return output
}
