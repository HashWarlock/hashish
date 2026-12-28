module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { Graph, field, str_field }
import hashish.internal.vroom
import json2

// A reference names a saved document in the selected room. A caller
// cannot supply a source product, a host path, file content or trust.
fn (h Harness) require_attachment_access(host Host, skills map[string]string, sending bool) ! {
	if !contracts.attachment_access('vroom.read' in skills, 'vroom.context' in skills,
		'vroom.generate' in skills, sending) {
		return error('Vroom file context access denied')
	}
	if host.interactive_map { h.check_interactive_feature(host, 'vroom.context', {}, skills)! }
}

// Check again after expansion and immediately before a durable receipt.
// A different approval must not authorize a packet from the old policy.
fn (h Harness) recheck_attachment_access(host Host, sending bool) ! {
	h.check_attachment_scope(host, sending, false)!
}

fn (h Harness) check_attachment_scope(host Host, sending bool, writing bool) ! {
	if host.identify()!.principal()! != host.user { return error('Vroom account changed') }
	current := host.open(h.root, false)!
	access := current.grants(host.user, host.actor)!
	if current.broker.product_id != h.broker.product_id || current.broker.pin != h.broker.pin {
		return error('Vroom file policy changed')
	}
	skills := current.map_skills(host.actor, access.workflow_only)
	current.require_attachment_access(host, skills, sending)!
	if writing && 'vroom.write' !in skills { return error('Vroom upload access changed') }
}

fn (h Harness) context_with_sources(host Host, room map[string]json2.Any, revision int,
	source map[string]json2.Any, budget int) !json2.Any {
	if revision <= 0 || revision > field(room, 'revision').int()
		|| str_field(room, 'product') != h.broker.product_id {
		return error('Vroom file revision unavailable')
	}
	id := str_field(room, 'id')
	mut tools := []json2.Any{}
	discover := model.discovery_requested(source)!
	if discover && 'includeSavedTools' !in source {
		h.require_tool_access(host, h.map_skills(host.actor, false))!
	} else if 'includeTools' in source {
		if field(source, 'includeTools') != json2.Any(true) { return error('Expected explicit tool selection') }
		_, tools = h.tool_setting(host, h.map_skills(host.actor, false), id, revision)!
	}
	files := if 'attachments' in source {
		durable.resolve_attachments(h.root, h.broker.product_id, id, revision, field(source, 'attachments'))!
	} else { []json2.Any{} }
	graph := h.view(host.actor, Graph{})!
	if 'allowToolCalls' in source {
		provider := str_field(source, 'provider')
		if field(source, 'allowToolCalls') != json2.Any(true) || provider !in h.broker.skills {
			return error('Model catalog reads unavailable')
		}
		worker := h.broker.skills[provider].worker
		limit := model.tool_call_limit(source, worker.max_tool_calls)!
		if discover {
			catalog := h.discovery_catalog(host.actor)
			initial := catalog.saved_selection(tools)
			scope := catalog.scope(initial)
			if ('includeSavedTools' in source) != (initial.add.len > 0)
				|| !contracts.discovery_allowed(worker.allow_tool_search, discover,
				str_field(source, 'toolSearchDigest') == scope, limit, catalog.tools.len) {
				return DiscoveryChanged{}
			}
			if 'saveToolMatches' in source {
				durable.require_match_capacity(h.root, h.broker.product_id, host.actor + '@' + host.user,
					id, revision, catalog.tools.map(it.name), limit)!
			}
			return vroom.discovery_packet(graph, room, budget, files, catalog.declarations(initial),
				h.graph.digest, limit, scope)!
		}
		offers := tools.filter(h.can_offer_read(host.actor, str_field(it.as_map(), 'name')))
		return vroom.read_packet_limit(graph, room, budget, files, offers, h.graph.digest, limit)!
	}
	return vroom.packet_with_sources(graph, room, budget, files, tools)!
}
