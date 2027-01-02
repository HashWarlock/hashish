module roomplugins

import hashish.internal.model
import json2

struct PanelRow {
	raw     json2.Any
	data    ControlFolder
	current json2.Any
	claim   string
}

struct PanelView {
	raw        json2.Any
	revision   int
	supervised bool
	last       int
	rows       []PanelRow
	paths      map[string]int
	claims     map[string]int
	needed     map[string][]string
	report     ControlReport
	failing    []json2.Any
}

fn panel_row(value json2.Any, projection map[string]json2.Any) !PanelRow {
	plugin := source_text(value, 'plugin')
	root := source_text(value, 'root')
	verdict := source_kind(source_value(value, 'verdict'))
	manifest := source_value(value, 'manifest')
	name := source_text(manifest, 'name')
	if !source_safe_text(plugin) || !source_safe_text(root) || verdict !in ['chosen', 'refused',
		'shadowed']
		|| (manifest !is json2.Null && !valid_plugin_name(name)) {
		return error(owner_invalid)
	}
	requires := if manifest is json2.Null {
		[]string{}
	} else {
		source_names(source_value(manifest, 'requires'))!
	}
	mut current := source_value(value, 'switch')
	mut claim := ''
	if verdict == 'chosen' && name != '' {
		claim = name
		if assigned := projection[name] { current = assigned }
	} else if verdict == 'refused' {
		// A unique prior identity is supplied only by the trusted base. A
		// claim authorizes retrying its switch, never loading a rejected file.
		claim = source_text(value, 'claim')
		if claim != '' && !valid_plugin_name(claim) { return error(owner_invalid) }
	}
	kind := source_kind(current)
	if (claim != '' || current !is json2.Null) && (kind !in ['required', 'free', 'locked']
		|| (kind != 'required' && source_value(current, 'on') !is bool)) {
		return error(owner_invalid)
	}
	data := ControlFolder{
		plugin:   plugin
		root:     root
		folder:   source_text(value, 'dir')
		name:     name
		requires: requires
		verdict:  verdict
		disabled: current !is json2.Null && kind != 'required' && !source_flag(current, 'on')
	}
	return PanelRow{value, data, current, claim}
}

fn owner_failures(raw json2.Any) !([]string, []json2.Any) {
	mut failed := []string{}
	mut order := []string{}
	mut entries := map[string]json2.Any{}
	for group in source_list(raw, 'failures') {
		host := source_value(group, 'host')
		key := if source_kind(host) == 'session' {
			'session:' + source_text(host, 'session')
		} else {
			source_kind(host)
		}
		for error_row in source_list(group, 'failed') {
			plugin := source_text(error_row, 'plugin')
			id := plugin + '\x00' + key
			if !source_safe_text(plugin) || !source_safe_text(key) || id in entries {
				return error(owner_invalid)
			}
			order << id
			failed << plugin
			entries[id] = json2.Any({
				'plugin':  json2.Any(plugin)
				'hostKey': key
				'host':    host
				'lines':   source_value(error_row, 'lines')
			})
		}
	}
	order.sort()
	mut rows := []json2.Any{}
	for id in order { rows << entries[id] or { return error(owner_invalid) } }
	return failed, rows
}

// Resolve the full catalog before clipping a page. Authentication,
// paths, switch authority and the list of active hosts are base data.
fn panel_view(text string) !PanelView {
	raw := source_body(text)!
	version := source_value(raw, 'revision')
	discovered := source_value(raw, 'discovery')
	if !source_uint(version) || version.i64() > 2147483647 || source_value(discovered, 'plugins') !is []json2.Any
		|| source_list(discovered, 'plugins').len > 1024 || source_value(raw, 'supervised') !is bool {
		return error(owner_invalid)
	}
	mut projection := map[string]json2.Any{}
	for entry in source_list(raw, 'projection') {
		name := source_text(entry, 'plugin')
		if !valid_plugin_name(name) || name in projection { return error(owner_invalid) }
		projection[name] = source_value(entry, 'switch')
	}
	mut rows := []PanelRow{}
	mut folders := []ControlFolder{}
	mut paths := map[string]int{}
	mut claims := map[string]int{}
	mut needed := map[string][]string{}
	for input in source_list(discovered, 'plugins') {
		row := panel_row(input, projection)!
		data := row.data
		key := data.root + '\x00' + data.plugin
		if key in paths || (row.claim != '' && row.claim in claims) { return error(owner_invalid) }
		paths[key] = rows.len
		if row.claim != '' { claims[row.claim] = rows.len }
		if data.verdict == 'chosen' && data.name != '' {
			for name in data.requires { needed[name] << data.name }
		}
		rows << row
		folders << data
	}
	mut installed := []RunningFolder{}
	for _, items in model.registry_entries(source_value(raw, 'applied').as_map(), 'kinds') {
		for entry in items.as_array() {
			installed << RunningFolder{source_text(entry, 'plugin'), source_text(entry, 'root'), source_text(entry, 'dir')}
		}
	}
	debt := source_value(raw, 'owed')
	mut priorities := []ControlSwitch{}
	for name, take in model.registry_entries(debt.as_map(), 'plugins') {
		priorities << ControlSwitch{name, take.str()}
	}
	mut repositories := []OwedSource{}
	for item in source_list(debt, 'repositories') {
		repositories << OwedSource{source_text(item, 'repository'), source_key(item)}
	}
	marks := source_value(raw, 'marks')
	failed, failing := owner_failures(raw)!
	policy := source_kind(source_value(source_value(raw, 'policy'), 'change'))
	summary := control_report(ControlInput{
		folders:      folders
		running:      installed
		failed:       failed
		dirty:        control_lines(marks, 'dirty')
		install:      control_lines(marks, 'install')
		restart:      control_lines(marks, 'restart')
		base:         source_list(marks, 'base').len > 0
		switches:     priorities
		repositories: repositories
		policy:       if policy == '' { 'same' } else { policy }
		updates:      source_value(raw, 'available').int()
	})!
	record := source_value(raw, 'lastApply')
	number := source_value(record, 'seq')
	if record !is json2.Null && (!source_uint(number) || number.i64() > 2147483647 || number.int() < 1) {
		return error(owner_invalid)
	}
	return PanelView{
		raw:        raw
		revision:   version.int()
		supervised: source_flag(raw, 'supervised')
		last:       number.int()
		rows:       rows
		paths:      paths
		claims:     claims
		needed:     needed
		report:     summary
		failing:    failing
	}
}

fn (d PanelView) dependents(row PanelRow) []string {
	if row.data.verdict != 'chosen' || row.data.name == '' { return []string{} }
	if 'neededBy' in row.raw.as_map() { return control_lines(row.raw, 'neededBy') }
	return d.needed[row.data.name]
}

fn (d PanelView) changes() json2.Any {
	mut entries := []json2.Any{}
	for item in d.report.changes {
		mut change := {
			'kind': json2.Any(item.kind)
			'why':  json2.Any(model.strings_any(item.why))
		}
		if item.kind == 'repository' {
			change['repository'] = json2.Any(item.repository)
			change['source'] = json2.Any(item.source)
		} else {
			change['name'] = if item.name != '' {
				json2.Any(item.name)
			} else {
				json2.Any(json2.null)
			}
			if item.kind == 'plugin' { change['plugin'] = json2.Any(item.plugin) }
		}
		entries << json2.Any(change)
	}
	return json2.Any(entries)
}
