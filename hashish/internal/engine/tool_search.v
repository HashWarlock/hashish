module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, sorted_keys, str_field, string_list }
import hashish.internal.security { outcome_matches }
import hashish.internal.toolsearch
import json2

fn (h Harness) require_tool_access(host Host, skills map[string]string) ! {
	if !contracts.tool_selection_access('vroom.read' in skills, 'vroom.write' in skills,
		'vroom.context' in skills, 'vroom.generate' in skills) {
		return error('Vroom tool selection denied')
	}
	if host.interactive_map { h.check_interactive_feature(host, 'vroom.context', {}, skills)! }
}

// Conditional directives can change with catalog data even while the
// policy stays pinned. Check those denials as well as the principal.
fn (h Harness) recheck_tool_access(host Host) ! {
	if host.identify()!.principal()! != host.user { return error('Vroom account changed') }
	current := host.open(h.root, false)!
	access := current.grants(host.user, host.actor)!
	if current.broker.product_id != h.broker.product_id || current.broker.pin != h.broker.pin
		|| current.broker.denied != h.broker.denied
		|| !current.broker.same_role_scope(h.broker) {
		return error('Vroom tool policy changed')
	}
	current.require_tool_access(host, current.map_skills(host.actor, access.workflow_only))!
}

// Filter before ranking so unavailable skills cannot affect document
// frequencies, order or counts. Never accept a caller-supplied schema.
fn (h Harness) deferred_catalog(actor string, skills map[string]string) []toolsearch.Tool {
	mut catalog := []toolsearch.Tool{}
	for name in sorted_keys(h.broker.skills.keys()) {
		skill := h.broker.skills[name]
		step := skill.steps[0] or { continue }
		permitted := if _ := h.broker.authorize(actor, name) { true } else { false }
		if !contracts.deferred_read(step, permitted, skill.steps.len == 1,
			skill.worker.name == '' && skill.backend == '', !step.starts_with('vroom.') || step in skills) {
			continue
		}
		tool := toolsearch.Tool{
			name:        name
			description: skill.description
			parameters:  skill.input_schema()
			deferred:    true
		}
		if outcome_matches('noCredentials', json2.Any(json2.null), declaration(tool)) {
			catalog << tool
		}
	}
	return catalog
}

fn declaration(tool toolsearch.Tool) json2.Any {
	return {
		'name':        json2.Any(tool.name)
		'description': tool.description
		'inputSchema': tool.parameters
	}
}

fn (h Harness) tool_setting(host Host, skills map[string]string, id string, revision int) !(int, []json2.Any) {
	h.require_tool_access(host, skills)!
	at, names := durable.tool_names(h.root, h.broker.product_id, host.actor + '@' + host.user, id, revision)!
	if names.len == 0 { return at, []json2.Any{} }
	selection := toolsearch.Selection{ add: names }
	return at, selection.offered(h.deferred_catalog(host.actor, skills)).map(declaration(it))
}

fn (h Harness) edit_tool_setting(host Host, skills map[string]string, args map[string]json2.Any) !json2.Any {
	h.require_tool_access(host, skills)!
	revision, limit := durable.tool_request(args)!
	actor := host.actor + '@' + host.user
	guard := fn [h, host] () ! { h.recheck_tool_access(host)! }
	if limit == 0 {
		return durable.save_tool_names(h.root, h.broker.product_id, actor, args, [], json2.null, guard)!
	}
	// Replay against the original branch cut. A later load or clear
	// must not change a lost response, even after a process restart.
	_, names := durable.tool_names(h.root, h.broker.product_id, actor, str_field(args, 'id'), revision)!
	selection := toolsearch.Selection{ add: names }
	candidates := selection.remaining(h.deferred_catalog(host.actor, skills))
	result := toolsearch.search(candidates, str_field(args, 'query'), limit)!
	loaded := string_list(field(result.as_map(), 'details').as_map(), 'loaded')
	next := selection.load(loaded)
	if next.add.len > 32 { return error('Clear the current tools or reduce the search limit') }
	return durable.save_tool_names(h.root, h.broker.product_id, actor, args, next.add, result, guard)!
}
