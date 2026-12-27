module durable

import hashish.internal.contracts
import hashish.internal.model { field, loaded_tool_names, str_field, strings_any }
import hashish.internal.toolsearch
import json2

pub struct AgentTool {
pub:
	name     string
	callers  []string = ['model', 'tools']
	deferred bool
}

pub struct AgentExtension {
pub:
	name     string
	tools    []AgentTool
	sections []string
}

pub struct ConversationHook {
pub:
	name  string
	apply fn (json2.Any) !json2.Any @[required]
}

// authorize is a short, non-reentrant check. All callbacks run in the host.
// Registration describes availability and never authorizes execution.
pub struct ConversationHost {
pub:
	authorize fn (string, string) bool @[required]
	installed []AgentExtension
	defaults  ?[]string
	created   []ConversationHook
}

// Bind a detached registry. The grants can still change during a callback.
fn (host ConversationHost) bind() !ConversationHost {
	if host.installed.len > 64 || host.created.len > 16 { return error(agent_invalid) }
	mut installed := []AgentExtension{}
	mut tools := 0
	mut sections := 0
	for ext in host.installed {
		if !task_label(ext.name) || installed.any(it.name == ext.name)
			|| ext.sections.any(!task_label(it)) {
			return error(agent_invalid)
		}
		tools += ext.tools.len
		sections += ext.sections.len
		if tools > 128 || sections > 128 { return error(agent_invalid) }
		mut defs := []AgentTool{}
		for tool in ext.tools {
			if !task_label(tool.name) || tool.callers.len > 2 || tool.callers.any(it !in [
				'model',
				'tools',
			]) {
				return error(agent_invalid)
			}
			defs << AgentTool{ ...tool, callers: tool.callers.clone() }
		}
		installed << AgentExtension{ext.name, defs, ext.sections.clone()}
	}
	mut names := []string{}
	for hook in host.created {
		if hook.name == 'init' || !task_label(hook.name) || hook.name in names {
			return error(agent_invalid)
		}
		names << hook.name
	}
	bound := ConversationHost{ ...host, installed: installed, created: host.created.clone() }
	if defaults := host.defaults {
		agent_names(strings_any(defaults))!
		return ConversationHost{ ...bound, defaults: defaults.clone() }
	}
	return bound
}

fn agent_selection(preference json2.Any) toolsearch.Selection {
	if preference is []json2.Any {
		return toolsearch.Selection{ explicit: true, names: preference.map(it.str()) }
	}
	edit := preference.as_map()
	return toolsearch.Selection{ add: agent_list(edit, 'add'), remove: agent_list(edit, 'remove') }
}

fn agent_order(names []string, preference json2.Any) []string {
	edit := agent_selection(preference)
	if edit.explicit { return loaded_tool_names([], edit.names) }
	return loaded_tool_names([], loaded_tool_names(names, edit.add)).filter(it !in edit.remove)
}

fn (host ConversationHost) resolve(state json2.Any) !json2.Any {
	stored := state.as_map()
	mut active := map[string]json2.Any{}
	for key in ['model', 'thinkingLevel', 'instructions', 'cwd', 'maxTurns', 'compaction'] {
		if key in stored { active[key] = tail_snapshot(field(stored, key)) }
	}
	if 'model' in stored {
		ref := field(stored, 'model').as_map()
		if !host.authorize('model', str_field(ref, 'provider') + '/' + str_field(ref, 'modelId')) {
			return error(agent_invalid)
		}
	}
	if 'thinkingLevel' !in stored { active['thinkingLevel'] = 'off' }
	defaults := host.defaults or { host.installed.map(it.name) }
	selected := agent_order(defaults, field(stored, 'extensions'))
	mut extensions := []string{}
	mut sections := []string{}
	mut registered := map[string]AgentTool{}
	for name in selected {
		if !host.authorize('extension', name) { continue }
		for ext in host.installed {
			if ext.name != name { continue }
			extensions << name
			sections = loaded_tool_names(sections, ext.sections)
			// Replacement keeps the original insertion position.
			for tool in ext.tools { registered[tool.name] = tool }
		}
	}
	if 'instructions' in stored { sections << 'instructions' }
	mut callable := []string{}
	mut catalog := []toolsearch.Tool{}
	enabled := agent_order(registered.keys(), field(stored, 'tools'))
	for name in enabled {
		tool := registered[name] or { continue }
		allowed := host.authorize('tool', name)
		if contracts.agent_callable(name in registered, allowed, name in enabled, 'tools' in tool.callers) {
			callable << name
		}
		if contracts.agent_callable(name in registered, allowed, name in enabled, 'model' in tool.callers) {
			catalog << toolsearch.Tool{ name: name, deferred: tool.deferred }
		}
	}
	offers := agent_selection(field(stored, 'modelTools'))
	active['extensions'] = strings_any(extensions)
	active['sections'] = strings_any(sections)
	active['tools'] = strings_any(offers.offered(catalog).map(it.name))
	active['deferred'] = strings_any(offers.remaining(catalog).map(it.name))
	active['callable'] = strings_any(callable)
	return active
}
