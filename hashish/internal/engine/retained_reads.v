module engine

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { digest, field, parse_json, str_field }
import hashish.internal.vroom
import json2

// Restore exactly the committed prefix, never dispatching a tool. Even
// during recovery the broker must still offer each call in its original
// position. A pending intent, if any, is handled by the live read loop.
fn (h Harness) restore_reads(actor string, input map[string]json2.Any, task map[string]json2.Any,
	rebinding bool) !(map[string]json2.Any, durable.ReadProjection) {
	history := if 'toolHistory' in task { field(task, 'toolHistory').as_array() } else { []json2.Any{} }
	outputs := field(task, 'toolOutputs').as_array()
	calls := history.len + int('toolIntent' in task)
	mut turn := input.clone()
	mut hashes := []string{}
	for i, value in outputs {
		record := if i < history.len { history[i].as_map() } else { task }
		intent := field(record, if i < history.len { 'intent' } else { 'toolIntent' }).as_map()
		expected := str_field(record, if i < history.len { 'digest' } else { 'toolOutputDigest' })
		packet := field(turn, 'context').as_map()
		call := h.catalog_call(actor, packet, intent)!
		if contracts.retained_action(call.step != 'tool_search', expected != '', calls, outputs.len, i) != 1 {
			return error('Saved catalog read unavailable')
		}
		h.check_read_sources(call.step, parse_json(value.str())!)!
		next := vroom.with_tool_result(packet, intent, value.str())!
		hash := digest(next)
		if !rebinding && hash != expected { return error('Saved catalog read changed') }
		hashes << hash
		turn['context'] = next
		turn['requestId'] = field(intent, 'requestId')
	}
	return turn, durable.ReadProjection{
		base:   str_field(field(input, 'context').as_map(), 'digest')
		hashes: hashes
	}
}

// Validate both the old and prospective packets against the original
// tool selection and current grants. Only digests leave this callback.
fn (h Harness) project_reads(host Host, room map[string]json2.Any,
	task map[string]json2.Any) !durable.ReadProjection {
	current := h.summary_authority(host, true)!
	if !current.approved_model(host.actor, turn_choice(task)) || 'allowToolSearch' in task
		|| str_field(task, 'actor') != host.actor + '@' + host.user {
		return error('Catalog recovery unavailable')
	}
	access := current.grants(host.user, host.actor)!
	skills := current.map_skills(host.actor, access.workflow_only)
	current.require_tool_access(host, skills)!
	if 'attachments' in task { current.require_attachment_access(host, skills, true)! }
	cut := field(task, 'inputRevision').int()
	packet := current.context_with_sources(host, room, cut, task, 32768)!
	_, projection := current.restore_reads(host.actor, {'context':packet}, task,
		field(room, 'revision').int() != cut)!
	return projection
}
