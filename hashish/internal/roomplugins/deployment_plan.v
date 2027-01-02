module roomplugins

import hashish.internal.model
import json2

struct DeploymentArtifact {
	claim    string
	manifest string
	root     string
	dir      string
	digest   string
}

struct DeploymentFolder {
	root    string
	base    bool
	refused bool
	digest  string
	row     json2.Any = json2.null
	facets  map[string]DeploymentArtifact
	claim   string
}

struct DeploymentPlan {
	digest   string
	items    map[string]DeploymentFolder
	problems []json2.Any
}

fn (p DeploymentPlan) repair(plugin string, item DeploymentFolder) !DeploymentPlan {
	mut items := p.items.clone()
	for name, other in items {
		if name != plugin && other.claim == item.claim { return error(owner_invalid) }
	}
	items[plugin] = item
	return DeploymentPlan{ items: items, problems: p.problems }
}

// Input is a complete inventory from trusted discovery. The only file
// paths used for the owner's reader are derived here, never from a call.
fn deployment_plan(raw string) !DeploymentPlan {
	input := source_body(raw)!
	if input.as_map().len != 2 || source_value(input, 'plugins') !is []json2.Any || source_value(input, 'problems') !is []json2.Any || source_list(input, 'plugins').len > 256 || source_list(input, 'problems').len > 256 {
		return error(owner_invalid)
	}
	mut items := map[string]DeploymentFolder{}
	mut claims := map[string]bool{}
	mut problems := []json2.Any{}
	for value in source_list(input, 'plugins') {
		name := source_text(value, 'plugin')
		if name in items { return error(owner_invalid) }
		row := deployment_folder(value, name)!
		if row.claim != '' {
			if row.claim in claims { return error(owner_invalid) }
			claims[row.claim] = true
		}
		items[name] = row
	}
	for entry in source_list(input, 'problems') {
		if entry !is string || !source_safe_text(entry.str()) { return error(owner_invalid) }
		problems << json2.Any({
			'path': json2.Any(entry.str())
		})
	}
	return DeploymentPlan{model.digest(input), items, problems}
}

fn deployment_folder(value json2.Any, plugin string) !DeploymentFolder {
	key := source_text(value, 'root')
	base := source_flag(value, 'base')
	if !failure_label(plugin) || plugin.contains('/') || plugin.starts_with('.') || !source_safe_text(key) || value.as_map().len != 7 || source_value(value, 'base') !is bool || source_value(value, 'approved') !is bool || source_value(value, 'single') !is bool || source_value(value, 'manifest') !is string || source_value(value, 'facets') !is map[string]json2.Any {
		return error(owner_invalid)
	}
	dir := if base { 'builtin/' + plugin } else { 'plugins/' + plugin }
	raw := source_text(value, 'manifest')
	info := read_manifest(raw, base)
	mut reason := ''
	if source_flag(value, 'single') {
		reason = 'a plugin needs a folder with plugin.json'
	} else if info.problem != '' || !model.unique_json_keys(raw, model.parse_json(raw)!) {
		reason = 'invalid plugin.json'
	} else if !source_flag(value, 'approved') || (!base && reserved_name(info.name)) {
		reason = 'plugin not approved'
	}
	mut facets := map[string]DeploymentArtifact{}
	for kind, digest in source_value(value, 'facets').as_map() {
		if kind !in ['server', 'worker', 'web'] || digest !is string || !model.valid_digest(digest.str()) {
			return error(owner_invalid)
		}
		if reason == '' {
			facets[kind] = DeploymentArtifact{info.name, model.sha(raw), key, dir, digest.str()}
		}
	}
	if reason == '' && facets.len == 0 { return error(owner_invalid) }
	refused := reason != ''
	mut manifest := json2.Any(json2.null)
	mut mode := json2.Any(json2.null)
	if !refused {
		manifest = json2.Any({
			'name':        json2.Any(info.name)
			'title':       info.title
			'version':     info.version
			'requires':    model.strings_any(info.requires)
			'description': info.description
			'icon':        info.icon
		})
		mode = if base {
			json2.Any({
				'kind': json2.Any('required')
				'why':  json2.Any({
					'kind': json2.Any('base')
				})
			})
		} else {
			json2.Any({
				'kind': json2.Any('free')
				'on':   true
				'from': 'app'
			})
		}
	}
	mut fields := {
		'plugin':       json2.Any(plugin)
		'root':         json2.Any(key)
		'dir':          json2.Any(dir)
		'origin':       json2.Any(if base { 'built-in' } else { 'yours' })
		'rootRequired': json2.Any(base)
		'manifest':     manifest
		'warnings':     json2.Any(model.strings_any(info.warnings))
		'verdict':      json2.Any({
			'kind':   json2.Any(if refused { 'refused' } else { 'chosen' })
			'reason': reason
		})
		'switch':       mode
	}
	if !refused { fields['location'] = json2.Any(dir) }
	return DeploymentFolder{key, base, refused, model.digest(value), json2.Any(fields), facets, if refused {
		''
	} else {
		info.name
	}}
}
