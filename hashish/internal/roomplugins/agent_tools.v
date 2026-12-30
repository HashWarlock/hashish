module roomplugins

import hashish.internal.model
import json2

fn control_arguments(method string, text string) !json2.Any {
	args := source_body(text)!
	mut fields := args.as_map().clone()
	match method {
		'apply', 'restart', 'list', 'sources', 'check_updates' {
			if fields.len != 0 { return error(agent_control_invalid) }
		}
		'config' {
			if fields.len > 0 && (fields.len != 1 || source_value(args, 'check') !is bool) {
				return error(agent_control_invalid)
			}
		}
		'errors' {
			if fields.len > 0 && (fields.len != 1 || !valid_plugin_name(source_text(args, 'plugin'))) {
				return error(agent_control_invalid)
			}
		}
		'switch' {
			names := source_names(source_value(args, 'plugins'))!
			if fields.keys().any(it !in ['plugins', 'on', 'others']) || names.len == 0
				|| source_value(args, 'on') !is bool || ('others' in fields && source_text(args, 'others') !in [
				'leave',
				'ask',
			]) {
				return error(agent_control_invalid)
			}
			if source_text(args, 'others') == 'ask' { fields.delete('others') }
		}
		'install', 'remove', 'retry', 'update' {
			if method == 'update' && fields.len == 0 { return args }
			if method == 'install' {
				if 'turnOn' !in fields { fields['turnOn'] = json2.Any([]json2.Any{}) }
				source_names(fields['turnOn'] or { return error(agent_control_invalid) })!
			}
			if fields.len != (if method == 'install' { 2 } else { 1 }) || !source_safe_text(source_key(args)) {
				return error(agent_control_invalid)
			}
			key := source_key(args)
			if key.starts_with('git:') || key.starts_with('npm:') || key.starts_with('https://') {
				remote_spec(key)!
			} else if key.contains('://') {
				return error(agent_control_invalid)
			}
		}
		'new' {
			creation_manifest(args)!
			if !source_safe_text(source_text(args, 'folder')) {
				return error(agent_control_invalid)
			}
		}
		else { return error(agent_control_invalid) }
	}
	return json2.Any(fields)
}

// Use the same state projection and switch planner as the owner panel.
// No owner view or owner identity is issued to a worker.
fn (a AgentAction) runtime_panel() !&PanelHub {
	mut h := &PanelHub{
		issued: a.generation
		owner:  fn [a] () i64 {
			if !a.live() { return 0 }
			return a.generation
		}
		base:   fn [a] (op string, payload string, issued i64) !string {
			if issued != a.generation || !a.live() { return error(agent_control_denied) }
			if a.agent.runtime.catalog_only {
				catalog := a.catalog()!
				defer { catalog.close() }
				return catalog.panel_operation(op, payload, issued)!
			}
			return a.exchange(op, payload)!
		}
	}
	h.refresh()!
	return h
}

fn (a AgentAction) execute(args json2.Any) !ControlResult {
	if a.method == 'config' {
		return control_config(a.read('config', a.payload)!, source_flag(args, 'check'))!
	}
	if a.method !in ['list', 'switch', 'errors', 'apply'] {
		return a.source_tool(args)!
	}
	mut hub := a.runtime_panel()!
	defer { hub.stop() }
	match a.method {
		'list' {
			listed := hub.view.plugin_list()
			return control_result(json2.Any({
				'plugins': source_value(listed, 'plugins')
			}), control_lines(listed, 'lines'), false)
		}
		'errors' {
			return control_pages(source_value(hub.view.raw, 'pageErrors'), hub.view.control_names(),
				source_text(args, 'plugin'))!
		}
		'switch' {
			reply := hub.switch_now(args, false)!
			words := owner_switch_words(reply, source_names(source_value(args, 'plugins'))!, source_flag(args, 'on'))
			mut lines := control_lines(words, 'lines')
			for i, line in lines {
				lines[i] = line.replace('pi-roam restart', control_prefix + 'restart')
			}
			return control_result(reply, lines, !source_flag(words, 'ok'))
		}
		'apply' {
			before := hub.view
			result := a.read('apply', model.encode({
				'revision': json2.Any(before.revision)
			}))!
			if source_kind(result) == 'released' && result.as_map().len == 1 {
				return ControlResult{'released', '{}', []string{}}
			}
			hub.refresh()!
			return control_applied(before, hub.view, result)!
		}
		else { return error(agent_control_invalid) }
	}
}
