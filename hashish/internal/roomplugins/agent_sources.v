module roomplugins

import hashish.internal.model
import json2
import os

fn (a AgentAction) catalog() !SourceHost {
	w := a.agent.worker
	check := fn [a] () i64 {
		if !a.live() { return 0 }
		return a.generation
	}
	review := a.agent.runtime.review or { return error(agent_control_denied) }
	return source_host(a.agent.root, w.product, w.principal, w.started, check, a.agent.runtime.clock, review)!
}

// Installation alone grants no execution rights. A live base must
// acknowledge the reviewed source before a tool can report delivery.
fn (a AgentAction) rollout(install json2.Any) json2.Any {
	if source_kind(install) !in ['installed', 'changed'] || a.agent.runtime.catalog_only
		|| source_kind(source_value(install, 'rollout')) != 'none' {
		return install
	}
	if source_kind(install) == 'changed' && source_list(install, 'sources').len == 0 {
		return install
	}
	mut fields := install.as_map().clone()
	mut status := source_problem('owed', 'Runtime confirmation pending')
	if result := a.read('rollout', model.encode(install)) {
		if source_kind(result) == 'applied' && source_text(result, 'receipt') == a.digest {
			status = json2.Any({
				'kind':   json2.Any('applied')
				'record': source_value(result, 'record')
			})
		}
	}
	fields['rollout'] = status
	return json2.Any(fields)
}

fn (a AgentAction) create(host SourceHost, args json2.Any) !ControlResult {
	workspace := a.agent.runtime.workspace
	if workspace == '' { return control_problem('No authoring workspace is available.') }
	name := source_text(args, 'name')
	typed := source_text(args, 'folder')
	leaf := typed.replace('\\', '/').all_after_last('/')
	if leaf.trim_space() != leaf {
		return control_problem('A new plugin folder needs no space at the start or end of its last name.')
	}
	mut h := a.runtime_panel()!
	defer { h.stop() }
	if name in h.view.claims || host.host.state.by_name(name) != none {
		return control_problem(name + ' is a plugin of this Pi already')
	}
	made := host.host.make_source(args, workspace, a.agent.runtime.protected, true) or {
		match err.msg() {
			'Target is in or holds the plugin root' {
				return control_problem('This folder is in or holds the plugin root ' + os.join_path(workspace, 'plugins') +
					': new makes a plugin as a source in a folder of its own')
			}
			'Target already exists' {
				return control_problem('The target already exists: new makes a new folder')
			}
			source_invalid { return control_problem('Invalid plugin folder') }
			else { return error(agent_control_denied) }
		}
	}
	response := create_and_add(name, made, control_prefix + 'restart', fn [host, a] (request string) !string {
		reply := host.call('add', request) or { return error('Installation reply unavailable') }
		return model.encode(a.rollout(source_body(reply)!))
	})
	value := source_body(response)!
	mut lines := ['Created ' + made.folder]
	lines << control_lines(value, 'lines')
	return control_result(value, lines, source_flag(value, 'failed'))
}

fn (a AgentAction) source_tool(args json2.Any) !ControlResult {
	host := a.catalog()!
	defer { host.close() }
	if a.method == 'new' { return a.create(host, args)! }
	if a.method in ['check_updates', 'sources'] {
		name := if a.method == 'sources' { 'plugin-sources' } else { 'plugin-check-updates' }
		value := source_body(host.call(name, '{}')!)!
		mut lines := control_lines(value, 'lines')
		if lines.len == 0 { lines << 'No plugin sources.' }
		return control_result(json2.Any({
			'sources': source_value(value, 'sources')
		}), lines, false)
	}
	method := match a.method {
		'install' { 'add' }
		'remove' { 'removeSource' }
		'retry' { 'retrySource' }
		'update' { 'update' }
		else { return error(agent_control_invalid) }
	}
	mut payload := a.payload
	if method != 'add' && 'source' in args.as_map() {
		key, _ := host.host.identity(source_key(args), '') or {
			return control_problem('Invalid plugin source')
		}
		payload = model.encode({
			'source': json2.Any(key)
		})
		if host.host.state.by_key(key) == none {
			return control_problem('control: no such plugin source is listed')
		}
	}
	raw := host.call(method, payload)!
	value := a.rollout(source_body(raw)!)
	answer := source_answer(value, control_prefix + 'restart')!
	return control_result(value, answer.lines, answer.failed)
}
