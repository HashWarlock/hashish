module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import json2

// Treat the file display as an allowlist. Never pass through a whole file,
// layer, keeper entry or leaf, even from a trusted display adapter.
fn control_config(data json2.Any, check bool) !ControlResult {
	if source_value(data, 'files') !is []json2.Any || source_value(data, 'checked') !is bool
		|| source_list(data, 'files').len > 256 {
		return error(agent_control_denied)
	}
	mut files := []json2.Any{}
	mut lines := []string{}
	for file in source_list(data, 'files') {
		name := source_text(file, 'name')
		if !name.ends_with('.json') || !mail_id(name) || source_value(file, 'layers') !is []json2.Any {
			return error(agent_control_denied)
		}
		lines << name
		mut layers := []json2.Any{}
		mut entries := []json2.Any{}
		mut allowed := map[string]bool{}
		for layer in source_list(file, 'layers') {
			label := source_text(layer, 'layer')
			if !mail_id(label) || source_value(layer, 'leaves') !is []json2.Any {
				return error(agent_control_denied)
			}
			mut leaves := []json2.Any{}
			for leaf in source_list(layer, 'leaves') {
				at := source_text(leaf, 'at')
				if !at.starts_with('/') || at.len > 512 { return error(agent_control_denied) }
				parts := at[1..].split('/')
				if parts.len > 12 || parts.any(!mail_id(it)) { return error(agent_control_denied) }
				if name == 'mcp.json' && (parts.len != 2 || parts[0] != 'mcpServers') {
					return error(agent_control_denied)
				}
				allowed[at] = true
				value := source_value(leaf, 'value')
				lock_key := parts.len == 3 && parts[0] == 'kinds' && parts[2] == 'lock'
				if contracts.plugin_agent_visible(name == 'pi.json', lock_key, value is bool) {
					leaves << json2.Any({
						'at':    json2.Any(at)
						'value': value
					})
					lines << '  ' + label + ' ' + at + ' ' + value.str()
				} else {
					leaves << json2.Any({
						'at':      json2.Any(at)
						'present': true
					})
					lines << '  ' + label + ' ' + at + ' (set)'
				}
			}
			layers << json2.Any({
				'layer':  json2.Any(label)
				'leaves': leaves
			})
		}
		for entry in source_list(file, 'entries') {
			at := source_text(entry, 'at')
			state := source_text(entry, 'status')
			if at !in allowed || state !in ['applied', 'not-applied', 'waiting', 'held', 'next-start'] {
				return error(agent_control_denied)
			}
			entries << json2.Any({
				'at':     json2.Any(at)
				'status': state
				'text':   state
			})
			lines << '  ' + at + ' ' + state
		}
		files << json2.Any({
			'name':    json2.Any(name)
			'layers':  layers
			'entries': entries
		})
	}
	return control_result(json2.Any({
		'files':   json2.Any(files)
		'checked': check && source_flag(data, 'checked')
	}), lines, false)
}

fn (d PanelView) control_names() map[string]string {
	mut names := map[string]string{}
	for row in d.rows {
		if row.data.name != '' && row.data.verdict == 'chosen' {
			names[row.data.plugin] = row.data.name
		}
	}
	return names
}

// The runtime supplies authorized page errors in arrival order. Keep the
// newest twenty per path, then apply the optional declared-name filter.
fn control_pages(data json2.Any, names map[string]string, plugin string) !ControlResult {
	mut shown := []json2.Any{}
	mut rows := []PageErrorRow{}
	mut counts := map[string]int{}
	lost := source_value(data, 'dropped')
	if !source_uint(lost) || source_value(data, 'errors') !is []json2.Any {
		return error(agent_control_denied)
	}
	mut dropped := lost.i64()
	errors := source_list(data, 'errors')
	if errors.len > 10000 { return error(agent_control_denied) }
	for i := errors.len - 1; i >= 0; i-- {
		item := errors[i]
		path := source_text(item, 'plugin')
		name := names[path] or { path }
		if !contracts.plugin_agent_page(plugin != '', plugin == name, counts[path]) {
			if counts[path] >= 20 { dropped = contracts.page_incident_sum(dropped, 1) }
			continue
		}
		if item !is map[string]json2.Any || (path == '' && source_value(item, 'plugin') !is json2.Null)
			|| !source_uint(source_value(item, 'last')) || source_value(item, 'last').i64() > 253402300799999 {
			return error(agent_control_denied)
		}
		counts[path]++
		mut row := map[string]json2.Any{}
		for key in ['kind', 'message', 'where', 'component', 'stack', 'count', 'pages', 'first',
			'last', 'by', 'name', 'owner'] {
			row[key] = source_value(item, key)
		}
		row['plugin'] = if name == '' { json2.Any(json2.null) } else { json2.Any(name) }
		shown << json2.Any(row)
		by := source_value(item, 'by')
		actor := if by is map[string]json2.Any { source_kind(by) } else { source_text(item, 'by') }
		rows << PageErrorRow{name, source_kind(item), source_text(item, 'message'), source_text(item,
			'where'), source_text(item, 'component'), control_lines(item, 'stack'), source_value(item,
			'count').i64(), source_value(item, 'pages').int(), source_value(item, 'last').i64(), actor, source_text(item, 'name'), source_flag(item, 'owner')}
	}
	return control_result(json2.Any({
		'errors':  json2.Any(shown)
		'dropped': dropped
	}), page_error_lines(rows, dropped), false)
}

fn control_applied(before PanelView, after PanelView, data json2.Any) !ControlResult {
	record := source_value(data, 'record')
	seq := source_value(record, 'seq')
	if !source_uint(seq) || seq.i64() > 2147483647 || after.revision < before.revision
		|| !contracts.panel_record(true, before.last, seq.int(), after.last)
		|| model.encode(source_value(after.raw, 'lastApply')) != model.encode(record) {
		return error(agent_control_denied)
	}
	mut names := before.control_names()
	for path, name in after.control_names() { names[path] = name }
	mut labels := map[string]string{}
	for path, name in names { labels[path] = name + ' (' + path + ')' }
	mut touched := map[string]bool{}
	for step in source_list(data, 'steps') {
		for host in source_list(step, 'hosts') {
			if source_kind(host) != 'reloaded' { continue }
			changes := source_value(source_value(host, 'report'), 'plugins')
			for key in ['added', 'changed', 'removed'] {
				for path in control_lines(changes, key) { touched[path] = true }
			}
		}
	}
	mut counts := map[string]int{}
	for e in source_list(source_value(after.raw, 'pageErrors'), 'errors') {
		counts[source_text(e, 'plugin')]++
	}
	mut paths := touched.keys()
	paths.sort()
	mut plugins := []string{}
	mut errors := []json2.Any{}
	mut applied := []AppliedErrors{}
	for path in paths {
		label := labels[path] or { path }
		plugins << label
		if counts[path] == 0 { continue }
		applied << AppliedErrors{label, counts[path]}
		errors << json2.Any({
			'plugin': json2.Any(label)
			'errors': counts[path]
		})
	}
	answer := apply_lines(record, control_prefix + 'restart', labels)!
	mut lines := answer.lines.clone()
	if line := applied_errors_line(applied) { lines << line }
	return control_result(json2.Any({
		'kind':       json2.Any('applied')
		'plugins':    model.strings_any(plugins)
		'record':     record
		'pageErrors': errors
	}), lines, answer.failed)
}
