module engine

import hashish.internal.context
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { ModelToolCall, digest, encode, field, node_value, read_alias, read_arguments, str_field }
import hashish.internal.security { outcome_matches }
import hashish.internal.vroom
import json2

fn (h Harness) can_offer_read(actor string, name string) bool {
	if !read_alias(name) { return false }
	skill := h.broker.authorize(actor, name) or { return false }
	step := skill.steps[0] or { return false }
	return contracts.model_read_allowed(step, true, skill.steps.len == 1,
		skill.worker.name == '' && skill.backend == '')
}

// The provider can select one of the exact declarations in this packet.
// Never route a provider name through generic skill dispatch or use the
// actor's expanded graph, which may include cases and private memory.
fn (h Harness) catalog_call(actor string, packet map[string]json2.Any, call map[string]json2.Any) !(string, map[string]json2.Any) {
	name := str_field(call, 'name')
	offers := field(packet, 'modelTools').as_array()
	allowed := h.can_offer_read(actor, name)
	offered := offers.any(contracts.offered_tool(name == str_field(it.as_map(), 'name'), allowed))
	if str_field(packet, 'toolMode') != 'read' || str_field(packet, 'catalogDigest') != h.graph.digest
		|| !offered || ('replay' in call && !contracts.tool_replay_allowed(str_field(call, 'replay'),
		if allowed { 'safe' } else { 'never' }, offered)) {
		return error('Model tool unavailable')
	}
	skill := h.broker.authorize(actor, name)!
	args := read_arguments(call)!
	skill.validate_args(args)!
	return skill.steps[0], args
}

fn (h Harness) generation_reply(host Host, id string, task map[string]json2.Any,
	input map[string]json2.Any) !json2.Any {
	provider := str_field(task, 'provider')
	if 'allowToolCalls' !in task { return h.invoke(host, provider, input)! }
	mut saved := task.clone()
	if 'toolIntent' !in task {
		if answer := h.invoke(host, provider, input) {
			return answer
		} else {
			if err !is ModelToolCall { return error('Model read request failed') }
			call := err.detail.clone()
			h.catalog_call(host.actor, field(input, 'context').as_map(), call)!
			h.verify_release(host, id, task)!
			saved = durable.tool_intent(h.root, h.broker.product_id, str_field(task, 'actor'),
				id, str_field(task, 'id'), str_field(task, 'lease'), call)!.as_map().clone()
		}
	}
	span := host.trace.start(host.actor, 'vroom.tool_call', '')!
	continuation := h.catalog_continuation(host, id, saved, input) or {
		span.finish('denied')!
		return error('Model catalog read denied')
	}
	span.finish('success')!
	h.verify_release(host, id, saved)!
	durable.check_generation_lease(h.root, h.broker.product_id, str_field(saved, 'actor'),
		id, str_field(saved, 'id'), str_field(saved, 'lease'))!
	return h.invoke(host, provider, continuation)!
}

fn (h Harness) catalog_continuation(host Host, id string, task map[string]json2.Any,
	input map[string]json2.Any) !map[string]json2.Any {
	packet := field(input, 'context').as_map()
	intent := field(task, 'toolIntent').as_map()
	step, args := h.catalog_call(host.actor, packet, intent)!
	value := context.context_tool(h.graph, step, args)!
	h.check_read_sources(step, value)!
	output := encode(value)
	mut next := input.clone()
	next['requestId'] = field(intent, 'requestId')
	next['context'] = vroom.with_tool_result(packet, intent, output)!
	// Bind the replay to the exact bytes released to the second leg.
	hash := digest(field(next, 'context'))
	if 'toolOutputDigest' in task {
		if str_field(task, 'toolOutputDigest') != hash { return error('Catalog read changed') }
	} else {
		durable.tool_result(h.root, h.broker.product_id, str_field(task, 'actor'), id,
			str_field(task, 'id'), str_field(task, 'lease'), hash)!
	}
	return next
}

// Check complete source records as well as the exported bytes. A page or
// snippet can omit a sensitive field name while retaining its value.
fn (h Harness) check_read_sources(step string, value json2.Any) ! {
	if !outcome_matches('noCredentials', json2.Any(json2.null), value) {
		return error('Catalog read may contain credentials')
	}
	rows := match step {
		'context.query' { value.as_array() }
		'context.get' { [value] }
		'context.build' { field(value.as_map(), 'evidence').as_array() }
		else { return error('Invalid catalog read') }
	}
	mut pending := map[string]bool{}
	for row in rows { pending[str_field(row.as_map(), 'id')] = true }
	for node in h.graph.nodes {
		if node.id !in pending { continue }
		if !outcome_matches('noCredentials', json2.Any(json2.null), node_value(node)) {
			return error('Catalog record may contain credentials')
		}
		pending.delete(node.id)
	}
	if pending.len != 0 { return error('Missing catalog source') }
}
