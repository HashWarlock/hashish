module roomplugins

import hashish.internal.model
import json2

fn source_problem(kind string, why string) json2.Any {
	return {
		'kind': json2.Any(kind)
		'why':  why
	}
}

fn source_safe_text(text string) bool {
	return text.len in 1 .. 4097 && !text.bytes().any(it < 32 || it == 127)
		&& !text.to_lower().contains('bearer ')
}

fn source_request_safe(text string) bool {
	if !source_safe_text(text) { return false }
	if text.starts_with('git:') || text.starts_with('npm:') {
		remote_spec(text) or { return false }
		return true
	}
	return text.starts_with('dir:') && text.len > 4
}

fn source_request_matches(key string, text string) bool {
	if !source_safe_text(key) || !source_safe_text(text) { return false }
	if text.starts_with('dir:') { return text.len > 4 && text == key }
	if !text.starts_with('git:') && !text.starts_with('npm:') { return false }
	spec := remote_spec(text) or { return false }
	return spec.query.origin == key
}

// Only immutable, credential-free identities cross the update store.
// A fallback can belong to an older request. Match its package or remote
// here and compare the request, revision and running artifact on display.
fn source_artifact(key string, artifact json2.Any) bool {
	if artifact !is map[string]json2.Any { return false }
	mut request := key
	match source_kind(artifact) {
		'npm' {}
		'git' {
			request = 'git:' + source_text(artifact, 'url')
			ref := source_value(artifact, 'ref')
			match source_kind(ref) {
				'head' {}
				'commit' { request += '@' + source_text(artifact, 'commit') }
				'tag', 'branch' { request += '@' + source_text(ref, 'name') }
				else { return false }
			}
		}
		'dir' { return artifact.as_map().len == 2 && key == 'dir:' + source_text(artifact, 'path') }
		else { return false }
	}
	if !source_request_safe(request) { return false }
	pin := source_pin(request, artifact) or { return false }
	return pin.source == key
}

fn valid_update_result(row json2.Any, reply json2.Any) bool {
	if reply !is map[string]json2.Any { return false }
	n := reply.as_map().len
	key := source_key(row)
	match source_kind(reply) {
		'current' { return n == 1 }
		'failed' { return n == 2 && source_safe_text(source_text(reply, 'why')) }
		'blocked' {
			return n == 3 && source_safe_text(source_text(reply, 'needs'))
				&& source_artifact(key, source_value(reply, 'to'))
		}
		'available' {
			if n != 3 || 'blocked' !in reply.as_map() || !source_artifact(key, source_value(reply, 'to')) {
				return false
			}
			blocked := source_value(reply, 'blocked')
			return blocked is json2.Null || (blocked is map[string]json2.Any && blocked.as_map().len == 2
				&& source_safe_text(source_text(blocked, 'needs')) && source_artifact(key, source_value(blocked, 'to')))
		}
		else { return false }
	}
}

fn valid_check_entry(row json2.Any) bool {
	if row !is map[string]json2.Any || row.as_map().len != 6 { return false }
	return source_request_matches(source_key(row), source_text(row, 'request')) && source_uint(source_value(row, 'revision'))
		&& source_uint(source_value(row, 'checkedAt')) && source_artifact(source_key(row), source_value(row, 'against'))
		&& valid_update_result(row, source_value(row, 'result'))
}

fn source_names(v json2.Any) ![]string {
	if v !is []json2.Any || v.as_array().len > 256 { return error(source_invalid) }
	mut names := []string{}
	for item in v.as_array() {
		if item !is string || !valid_plugin_name(item.str()) || item.str() in names {
			return error(source_invalid)
		}
		names << item.str()
	}
	return names
}

fn valid_staged_source(staged json2.Any) bool {
	against := source_value(staged, 'against')
	gen := source_value(against, 'generation')
	items := source_list(staged, 'plugins')
	folder := source_kind(source_value(staged, 'artifact')) == 'dir'
	valid_copy := if folder {
		source_value(staged, 'copy') is json2.Null
	} else {
		source_safe_text(source_text(staged, 'copy'))
	}
	if !valid_copy || !source_request_matches(source_key(staged), source_text(staged, 'request'))
		|| !source_artifact(source_key(staged), source_value(staged, 'artifact'))
		|| !source_uint(source_value(against, 'revision')) || (gen !is json2.Null && !source_uint(gen))
		|| items.len > 256 || source_value(staged, 'plugins') !is []json2.Any
		|| source_value(staged, 'warnings') !is []json2.Any || source_value(staged, 'pinned') !is bool
		|| !source_safe_text(source_text(staged, 'label')) {
		return false
	}
	mut needed := []string{}
	for item in items {
		name := source_text(source_value(item, 'manifest'), 'name')
		if !valid_plugin_name(name) { return false }
		names := source_names(source_value(item, 'requires')) or { return false }
		needed << names
	}
	offered := source_names(source_value(staged, 'offered')) or { return false }
	return offered.all(it in needed)
}

fn valid_source_row(row json2.Any) bool {
	key := source_key(row)
	gen := source_value(row, 'generation')
	if !source_request_matches(key, source_text(row, 'request'))
		|| !source_safe_text(source_text(row, 'label')) || !source_uint(source_value(row, 'revision'))
		|| (gen !is json2.Null && !source_uint(gen))
		|| source_text(row, 'case') !in ['current', 'exact_recovery', 'changed', 'unshadowed',
			'dropped']
		|| source_text(row, 'layer') !in ['app', 'file', 'admin']
		|| source_value(row, 'admitted') !is bool || source_value(row, 'pinned') !is bool {
		return false
	}
	for field in ['wanted', 'running'] {
		v := source_value(row, field)
		if v !is json2.Null && !source_artifact(key, v) { return false }
	}
	return true
}

fn source_chosen(plugin json2.Any) bool {
	return source_kind(source_value(plugin, 'verdict')) == 'chosen' && source_value(plugin, 'manifest') !is json2.Null
}

fn (s &SourceDesk) preview(ticket string, staged json2.Any) json2.Any {
	mut known := map[string]string{}
	for row in s.plugins {
		if !source_chosen(row) { continue }
		value := source_value(row, 'switch')
		off := value !is json2.Null && source_kind(value) != 'required' && !source_flag(value, 'on')
		known[source_text(source_value(row, 'manifest'), 'name')] = if off { 'off' } else { 'on' }
	}
	mut plugins := []json2.Any{}
	for item in source_list(staged, 'plugins') {
		manifest := source_value(item, 'manifest')
		mut info := map[string]json2.Any{}
		for k in ['name', 'title', 'description', 'version'] { info[k] = source_value(manifest, k) }
		mut requires := []json2.Any{}
		for name in source_list(item, 'requires') {
			state := known[name.str()] or { 'missing' }
			requires << json2.Any({
				'name':  name
				'state': state
			})
		}
		info['requires'] = json2.Any(requires)
		plugins << json2.Any(info)
	}
	mut result := {
		'kind':    json2.Any('ready')
		'ticket':  json2.Any(ticket)
		'plugins': json2.Any(plugins)
	}
	for k in ['source', 'label', 'artifact', 'pinned', 'offered', 'warnings'] {
		result[k] = source_value(staged, k)
	}
	return result
}

fn (s &SourceDesk) needed_by(row json2.Any) []json2.Any {
	repo := source_text(row, 'repository')
	mut ours := map[string]bool{}
	for plugin in s.plugins {
		if source_text(plugin, 'plugin').all_before('/') == repo {
			ours[source_text(source_value(plugin, 'manifest'), 'name')] = true
		}
	}
	mut result := []json2.Any{}
	for plugin in s.plugins {
		info := source_value(plugin, 'manifest')
		name := source_text(info, 'name')
		if !source_chosen(plugin) || name in ours { continue }
		for need in source_list(info, 'requires') {
			if need.str() in ours {
				result << json2.Any({
					'plugin':   json2.Any(name)
					'requires': need
				})
			}
		}
	}
	return result
}

fn visible_source_state(row json2.Any, step string) json2.Any {
	if step != '' {
		return {
			'kind': json2.Any('working')
			'step': step
		}
	}
	pending := source_value(row, 'pending')
	if pending !is json2.Null {
		return {
			'kind':    json2.Any('pending')
			'pending': source_kind(pending)
			'why':     source_text(pending, 'why')
		}
	}
	if !source_flag(row, 'admitted') {
		return source_problem('refused', 'Not allowed by device policy')
	}
	state := source_value(row, 'state')
	mut out := {
		'kind': json2.Any(source_kind(state))
	}
	for key in ['why', 'at', 'range', 'runs', 'next'] {
		v := source_value(state, key)
		if v !is json2.Null { out[key] = v }
	}
	return out
}

fn (s &SourceDesk) list() []json2.Any {
	mut found := map[string][]string{}
	for plugin in s.plugins {
		if source_chosen(plugin) {
			key := source_text(plugin, 'plugin').all_before('/')
			found[key] << source_text(source_value(plugin, 'manifest'), 'name')
		}
	}
	mut keys := s.current.keys()
	keys.sort()
	mut result := []json2.Any{}
	for key in keys {
		row := s.current[key] or { continue }
		mut item := map[string]json2.Any{}
		for k in ['source', 'label', 'pinned', 'repository', 'boundary', 'running', 'wanted'] {
			item[k] = source_value(row, k)
		}
		if same_source_artifact(source_value(row, 'wanted'), source_value(row, 'running')) {
			item['wanted'] = json2.null
		}
		item['listing'] = json2.Any({
			'layer':   source_value(row, 'layer')
			'file':    source_value(row, 'listedIn')
			'shadows': source_value(row, 'shadows')
		})
		item['plugins'] = json2.Any(model.strings_any(found[source_text(row, 'repository')]))
		item['state'] = visible_source_state(row, s.steps[key])
		item['update'] = s.shown(row)
		result << json2.Any(item)
	}
	return result
}
