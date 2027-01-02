module engine

import hashish.internal.context as productcontext
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { ModelFailure, ModelToolCall, digest, encode, field, node_value, read_alias, read_arguments, str_field }
import hashish.internal.security { outcome_matches }
import hashish.internal.toolsearch
import hashish.internal.vroom
import json2
import time

fn (h Harness) can_offer_read(actor string, name string) bool {
	if !read_alias(name) { return false }
	skill := h.broker.authorize(actor, name) or { return false }
	step := skill.steps[0] or { return false }
	return contracts.model_read_allowed(step, true, skill.steps.len == 1,
		skill.worker.name == '' && skill.backend == '') && valid_read_description(skill.description)
}

// Keep the authorized selection for just this step. Recompute it after
// committing the intent, never across a lease change or worker request.
struct CatalogCall {
	step      string
	args      map[string]json2.Any
	catalog   DiscoveryCatalog
	selection toolsearch.Selection
}

// The provider can select one of the exact declarations in this packet.
// Never route a provider name through generic skill dispatch or use the
// actor's expanded graph, which may include cases and private memory.
fn (h Harness) catalog_call(actor string, packet map[string]json2.Any, call map[string]json2.Any) !CatalogCall {
	name := str_field(call, 'name')
	offers := field(packet, 'modelTools').as_array()
	discover := 'toolSearchDigest' in packet
	search := discover && name == 'tool_search'
	catalog := if discover { h.discovery_catalog(actor) } else { DiscoveryCatalog{} }
	selection := if discover { catalog.selection(packet)! } else { toolsearch.Selection{} }
	allowed := search || h.can_offer_read(actor, name)
	offered := offers.any(contracts.offered_tool(name == str_field(it.as_map(), 'name'), allowed))
	if str_field(packet, 'toolMode') != 'read' || str_field(packet, 'catalogDigest') != h.graph.digest
		|| !offered || ('replay' in call && !contracts.tool_replay_allowed(str_field(call, 'replay'),
		if allowed { 'safe' } else { 'never' }, offered)) {
		return error('Model tool unavailable')
	}
	args := read_arguments(call)!
	if search {
		model.discovery_arguments(args)!
		return CatalogCall{ step: 'tool_search', args: args, catalog: catalog, selection: selection }
	}
	skill := h.broker.authorize(actor, name)!
	skill.validate_args(args)!
	return CatalogCall{ step: skill.steps[0], args: args }
}

fn (h Harness) check_catalog_turn(host Host, id string, task map[string]json2.Any) ! {
	h.verify_release(host, id, task)!
	durable.check_generation_lease(h.root, h.broker.product_id, str_field(task, 'actor'),
		id, str_field(task, 'id'), str_field(task, 'lease'))!
}

// Reconstruct each prefix in order. A missing record, revoked grant, changed
// result or changed provider call ID invalidates the rest of the conversation.
fn (h Harness) replay_catalog_read(actor string, input map[string]json2.Any,
	record map[string]json2.Any) !map[string]json2.Any {
	next := h.catalog_step(actor, input, field(record, 'intent').as_map())!
	if str_field(record, 'digest') != digest(field(next, 'context')) {
		return error('Catalog history changed')
	}
	return next
}

struct CatalogReset {
	Error
}

fn (h Harness) generation_reply(host Host, id string, task map[string]json2.Any,
	input map[string]json2.Any, mut phase RoomPhase) !json2.Any {
	provider := str_field(task, 'provider')
	if 'allowToolCalls' !in task { return h.invoke(host, provider, input)! }
	limit := model.tool_call_limit(task, h.broker.skills[provider].worker.max_tool_calls)!
	mut turn := input.clone()
	mut saved := task.clone()
	mut completed := 0
	retain := 'retainToolResults' in task
	if retain && 'toolOutputs' in task {
		h.check_catalog_turn(host, id, task)!
		restored, projection := h.restore_reads(host.actor, input, task, false)!
		turn = restored.clone()
		completed = projection.hashes.len
		h.check_catalog_turn(host, id, task)!
	} else if 'toolHistory' in task {
		for item in field(task, 'toolHistory').as_array() {
			h.check_catalog_turn(host, id, task)!
			turn = h.replay_catalog_read(host.actor, turn, item.as_map())!
			completed++
		}
	}
	// run_generation has already checked the initial request and lease.
	// After a restart the latest intent may still need its result committed.
	for completed <= limit {
		if 'toolIntent' in saved && (!retain || 'toolOutputDigest' !in saved) {
			h.check_catalog_turn(host, id, saved)!
			if retain {
				prior := if 'toolHistory' in saved { field(saved, 'toolHistory').as_array().len } else { 0 }
				count := if 'toolOutputs' in saved { field(saved, 'toolOutputs').as_array().len } else { 0 }
				if contracts.retained_action(true, 'toolOutputDigest' in saved, prior + 1, count, completed) != 2 {
					return error('Catalog call already completed')
				}
			}
			action := if 'allowToolSearch' in saved && str_field(field(saved, 'toolIntent').as_map(), 'name') == 'tool_search' {
				'vroom.tool_discovery'
			} else { 'vroom.tool_call' }
			span := host.trace.start(host.actor, action, '')!
			turn = h.catalog_continuation(host, id, saved, turn, mut phase) or {
				span.finish('denied')!
				return error('Model catalog read denied')
			}
			span.finish('success')!
			if phase.lease_until == 0 { return CatalogReset{} }
			completed++
			h.check_catalog_turn(host, id, saved)!
		}
		if answer := h.invoke(host, provider, turn) {
			return answer
		} else {
			// Only a typed limit rejection after a committed pair can
			// authorize review. Other tool failures remain terminal.
			if err is ModelFailure && err.context_overflow && retain && completed > 0 { return err }
			if err !is ModelToolCall { return error('Model read request failed') }
			if !contracts.read_slot(limit, completed, false) {
				return error('Model read request failed')
			}
			call := err.detail.clone()
			packet := field(turn, 'context').as_map()
			h.catalog_call(host.actor, packet, call)!
			h.verify_release(host, id, saved)!
			actor := str_field(task, 'actor')
			job := str_field(task, 'id')
			lease := str_field(task, 'lease')
			if completed == 0 {
				saved = durable.tool_intent(h.root, h.broker.product_id, actor, id, job,
					lease, call)!.as_map().clone()
			} else {
				saved = durable.next_tool_intent(h.root, h.broker.product_id, actor, id, job,
					lease, call, digest(packet))!.as_map().clone()
			}
		}
	}
	return error('Catalog read budget exhausted')
}

fn (h Harness) catalog_step(actor string, input map[string]json2.Any,
	intent map[string]json2.Any) !map[string]json2.Any {
	packet := field(input, 'context').as_map()
	call := h.catalog_call(actor, packet, intent)!
	mut next := input.clone()
	next['requestId'] = field(intent, 'requestId')
	if call.step == 'tool_search' {
		expanded, text := call.expand_discovery(packet)!
		next['context'] = vroom.with_tool_result(expanded, intent, text)!
	} else {
		value := productcontext.context_tool(h.graph, call.step, call.args)!
		h.check_read_sources(call.step, value)!
		next['context'] = vroom.with_tool_result(packet, intent, encode(value))!
	}
	return next
}

fn (h Harness) catalog_continuation(host Host, id string, task map[string]json2.Any,
	input map[string]json2.Any, mut phase RoomPhase) !map[string]json2.Any {
	intent := field(task, 'toolIntent').as_map()
	next := h.catalog_step(host.actor, input, intent)!
	hash := digest(field(next, 'context'))
	if 'toolOutputDigest' in task {
		if str_field(task, 'toolOutputDigest') != hash { return error('Catalog read changed') }
	} else if 'retainToolResults' in task {
		packet := field(next, 'context').as_map()
		pair := if 'toolResults' in packet { field(packet, 'toolResults').as_array().last() }
			else { field(packet, 'toolResult') }
		if field(pair.as_map(), 'id') != field(intent, 'id') { return error('Mismatched catalog result') }
		h.check_catalog_turn(host, id, task)!
		phase.lease_until = durable.retain_tool_result(h.root, h.broker.product_id, str_field(task, 'actor'),
			id, str_field(task, 'id'), str_field(task, 'lease'), hash, str_field(intent, 'requestId'),
			str_field(pair.as_map(), 'output'))!
	} else if 'toolCallLimit' in task {
		phase.lease_until = durable.next_tool_result(h.root, h.broker.product_id, str_field(task, 'actor'), id,
			str_field(task, 'id'), str_field(task, 'lease'), hash, str_field(intent, 'requestId'))!
	} else {
		phase.lease_until = durable.tool_result(h.root, h.broker.product_id, str_field(task, 'actor'), id,
			str_field(task, 'id'), str_field(task, 'lease'), hash)!
	}
	// A post-tools reset closes the lease in the result transaction.
	// No new tools or second provider request may escape that boundary.
	if phase.lease_until == 0 { return next }
	if 'saveToolMatches' in task && str_field(intent, 'name') == 'tool_search' {
		// The discovery span covers the attempt. Count a load only if the
		// branch changed, excluding misses, concurrent edits and replays.
		timer := time.new_stopwatch()
		guard := fn [h, host, id, task] () ! { h.verify_release(host, id, task)! }
		changed := durable.save_tool_matches(h.root, h.broker.product_id, str_field(task, 'actor'),
			id, str_field(task, 'id'), str_field(task, 'lease'), field(next, 'context').as_map(), guard)!
		if changed { host.trace.event(host.actor, 'vroom.tool_load', '', 'success', timer)! }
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
