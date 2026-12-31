module durable

// Pi files-agent-tools.ts. These script-only tools use the normal
// durable host and its live approvals. There is no tool for signing in.
import hashish.internal.contracts
import hashish.internal.model
import json2

const workspace_mcp_names = ['pi__mcp__files__make', 'pi__mcp__files__config',
	'pi__mcp__files__configure']

fn (w McpFileWorkspace) accepts(op int, raw json2.Any) bool {
	if raw !is map[string]json2.Any { return false }
	input := raw.as_map()
	if input.len > 2 { return false }
	if op == 1 {
		if input.keys().any(it !in ['workspace', 'switches']) { return false }
		if 'workspace' in input && model.str_field(input, 'workspace') !in w.path { return false }
		if 'switches' !in input { return true }
	} else {
		if !model.valid_uuid(model.str_field(input, 'files')) { return false }
		if op == 2 { return input.len == 1 }
		if op != 3 || input.len != 2 { return false }
	}
	value := model.field(input, 'switches')
	if value !is map[string]json2.Any { return false }
	patch := value.as_map()
	if patch.len > 2 { return false }
	for key, cell in patch {
		if key !in ['machineFile', 'projectFile'] || cell !is bool { return false }
	}
	return true
}

fn (w McpFileWorkspace) ready(op int) bool {
	if w.actor != 'agent' || !w.held() || w.base.right('read') <= 0 { return false }
	if op == 2 { return true }
	root := w.base.read() or { return false }
	task := if op == 1 { 'make' } else { 'configure' }
	return w.right(w.path[0], task).admits(w.actor, task, root.locked)
}

fn (w McpFileWorkspace) invoke(op int, input json2.Any) !json2.Any {
	if !w.accepts(op, input) || !w.ready(op) {
		return error(mcp_switch_issue)
	}
	data := input.as_map()
	file_id := model.str_field(data, 'files')
	if op == 2 {
		row := w.inspect(file_id)!
		return {
			'switches': json2.Any({
				'machineFile': json2.Any(row.machine_file)
				'projectFile': row.project_file
			})
		}
	}
	at := if 'workspace' in data { w.path.index(model.str_field(data, 'workspace')) } else { 0 }
	if at < 0 { return error(mcp_switch_issue) }
	patch := if 'switches' in data { model.field(data, 'switches').as_map() } else { map[string]json2.Any{} }
	id := w.write(at, op == 1, file_id, '', patch, fn [w, op] () bool { return w.ready(op) })!
	if op == 1 { return {'files': json2.Any(id)} }
	// Never guess the state at a later read.
	return map[string]json2.Any{}
}

pub fn (w McpFileWorkspace) code_tools() ![]CodeTool {
	if !w.ready(2) { return error(mcp_switch_issue) }
	scope := model.sha([w.base.principal, w.base.product, w.path.join('/'),
		w.ticket.generation.str(), w.ticket.role].join('\x00'))
	mut tools := []CodeTool{}
	for i, name in workspace_mcp_names {
		op := i + 1
		tools << CodeTool{
			name: name
			version: 1
			script: true
			replay_safe: contracts.mcp_workspace_replay(op)
			binding: scope
			available: fn [w, op] (who string, product string, room string) bool {
				return who == w.base.principal && product == w.base.product && room == w.path[0] && w.ready(op)
			}
			accept: fn [w, op] (input json2.Any) bool {
				return w.accepts(op, input)
			}
			execute: fn [w, op] (_ string, input json2.Any) !json2.Any {
				return w.invoke(op, input) or { return error(mcp_switch_issue) }
			}
		}
	}
	return tools
}
