module vroom

import hashish.internal.context as productcontext
import hashish.internal.contracts
import hashish.internal.model { Graph, digest, encode, field, str_field, valid_digest }
import hashish.internal.security { outcome_matches }
import json2

pub fn validate_target(catalog Graph, args map[string]json2.Any) ! {
	target := str_field(args, 'target')
	hash := str_field(args, 'hash')
	if target == '' || !valid_digest(hash) || !catalog.nodes.any(it.id == target && it.hash == hash) {
		return error('Unknown or stale Vroom catalog record')
	}
}

// Resolve against the current authorized view, never an earlier snapshot
// supplied by a browser. A pin with a changed hash cannot silently rebind.
fn anchors(graph Graph, room map[string]json2.Any) !([]string, []string) {
	product := 'product:' + str_field(room, 'product')
	mut hashes := map[string]string{}
	for node in graph.nodes {
		hashes[node.id] = node.hash
	}
	if product !in hashes { return error('Vroom product not found') }
	mut ids := []string{}
	mut stale := []string{}
	mut pins := map[string]string{}
	mut ordered := []string{}
	for item in field(room, 'pins').as_array() {
		target := str_field(item.as_map(), 'target')
		if target in pins || target == '' { return error('Invalid Vroom pin') }
		pins[target] = str_field(item.as_map(), 'hash')
		if target != product { ordered << target }
	}
	ordered.prepend(product)
	for id in ordered {
		if contracts.vroom_anchor(id in hashes, hashes[id] == pins[id], id == product, id in pins) {
			ids << id
		} else {
			stale << id
		}
	}
	return ids, stale
}

// A versioned context packet is a local working set. The immutable
// transcript never becomes a reviewed comment or trusted instruction.
pub fn packet(graph Graph, room map[string]json2.Any, budget int) !json2.Any {
	return packet_with_attachments(graph, room, budget, [])!
}

// Only the host supplies resolved files. A transcript entry, room map
// or user prompt cannot introduce an attachment. Reserve each complete
// projection before allocating space to optional evidence and history.
pub fn packet_with_attachments(graph Graph, room map[string]json2.Any, budget int, files []json2.Any) !json2.Any {
	return packet_with_sources(graph, room, budget, files, [])!
}

// Model tool metadata is an explicit, untrusted reference. Reserve it
// before fitting evidence, scanning the packet and computing its digest.
pub fn packet_with_sources(graph Graph, room map[string]json2.Any, budget int, files []json2.Any,
	tools []json2.Any) !json2.Any {
	return source_packet(graph, room, budget, files, tools, '', 0, '')!
}

// A read can address catalog records outside the normal evidence cut.
// Pin the entire catalog and reserve continuation space on the first leg.
pub fn read_packet(graph Graph, room map[string]json2.Any, budget int, files []json2.Any,
	tools []json2.Any, catalog_digest string) !json2.Any {
	return read_packet_limit(graph, room, budget, files, tools, catalog_digest, 1)!
}

pub fn read_packet_limit(graph Graph, room map[string]json2.Any, budget int, files []json2.Any,
	tools []json2.Any, catalog_digest string, limit int) !json2.Any {
	if tools.len == 0 || !valid_digest(catalog_digest) || budget != 32768 || !contracts.read_budget(4, limit) {
		return error('Expected selected catalog tools')
	}
	return source_packet(graph, room, budget / 2, files, tools, catalog_digest, limit, '')!
}

// The saved prefix is empty unless the caller approved a combined offer.
pub fn discovery_packet(graph Graph, room map[string]json2.Any, budget int, files []json2.Any,
	tools []json2.Any, catalog_digest string, limit int, search_digest string) !json2.Any {
	if tools.len !in 1 .. 33 || !valid_digest(catalog_digest) || !valid_digest(search_digest) || budget != 32768
		|| limit < 2 || !contracts.read_budget(4, limit) || str_field(tools[0].as_map(), 'name') != 'tool_search' {
		return error('Invalid catalog search packet')
	}
	return source_packet(graph, room, budget / 2, files, tools, catalog_digest, limit, search_digest)!
}

fn source_packet(graph Graph, room map[string]json2.Any, budget int, files []json2.Any,
	tools []json2.Any, catalog_digest string, limit int, search_digest string) !json2.Any {
	if budget < 2048 || budget > 65536 { return error('Expected a budget of 2048 to 65536 bytes') }
	ids, stale := anchors(graph, room)!
	entries := field(room, 'entries').as_array()
	mut messages := []json2.Any{}
	reset := field(room, 'resetRevision').int()
	for item in entries {
		entry := item.as_map()
		action := str_field(entry, 'action')
		inherited := field(entry, 'inherited').bool()
		revision := field(entry, 'revision').int()
		if contracts.vroom_message(action, str_field(entry, 'message') != '', inherited, reset, revision)
			|| model.empty_assistant(entry, reset, revision) {
			messages << item
		}
	}
	// The indexed read can skip an older prefix before loading message bodies.
	// Count both the skipped prefix and any further exclusions by wire size.
	total := messages.len + field(room, 'omittedEntries').int()
	// Reserve room for framing, content hash, and omission counts. Prefer
	// current evidence and the newest contiguous suffix of the conversation.
	mut out := {
		'id': field(room, 'id')
		'product': field(room, 'product')
		'revision': field(room, 'revision')
		'trust': json2.Any('untrusted')
		'entries': json2.Any([]json2.Any{})
		'omittedEntries': json2.Any(total)
		'stale': json2.Any([]json2.Any{})
		'staleCount': json2.Any(stale.len)
		'bytes': json2.Any(65536)
		'digest': json2.Any('sha256:' + '0'.repeat(64))
	}
	if catalog_digest != '' {
		out['toolMode'] = 'read'
		out['catalogDigest'] = catalog_digest
		if limit > 1 { out['toolCallLimit'] = limit }
		if search_digest != '' {
			out['toolSearchDigest'] = search_digest
			if tools.len > 1 { out['initialToolCount'] = tools.len - 1 }
		}
	}
	if tools.len > 0 {
		if tools.len > 32 { return error('Too many Vroom tools') }
		out['modelTools'] = tools
	}
	if files.len > 0 {
		if files.len > 4 { return error('Too many Vroom attachments') }
		for file in files {
			if file !is map[string]json2.Any || str_field(file.as_map(), 'trust') != 'untrusted' {
				return error('Expected untrusted file context')
			}
		}
		out['attachments'] = files
	}
	// The reviewed text remains an untrusted, separately addressed note.
	// Include the entire note or fail if this request's budget is too small.
	if 'contextSummary' in room { out['contextSummary'] = field(room, 'contextSummary') }
	mut stale_list := []json2.Any{}
	mut allowance := budget / 8
	for target in stale {
		remaining := contracts.context_reserve(allowance, encode(json2.Any(target)).len, true)
		if remaining < 0 { break }
		allowance = remaining
		stale_list << json2.Any(target)
	}
	out['stale'] = stale_list
	available := budget - encode(out).len
	if available < 1024 { return error('Vroom metadata exceeds budget') }
	evidence_budget := if total == 0 { available } else { int_max(1024, available * 2 / 3) }
	base := productcontext.anchored_packet(graph, ids, evidence_budget)!.as_map()
	for key in ['rules', 'omittedRules', 'evidence', 'omitted'] { out[key] = field(base, key) }
	mut left := budget - encode(out).len
	if left < 0 { return error('Context budget exceeded') }
	mut kept := []json2.Any{}
	for i := messages.len - 1; i >= 0; i-- {
		entry := messages[i].as_map()
		mut note := {
			'message': field(entry, 'message')
			'role': json2.Any(if str_field(entry, 'action') == 'respond' { 'assistant' } else { 'user' })
			'revision': field(entry, 'revision')
			'at': field(entry, 'at')
			'trust': json2.Any('untrusted')
		}
		if 'message' !in entry {
			note['message'] = ''
			note['emptyTurn'] = true
		}
		if 'sourceId' in entry { note['sourceId'] = field(entry, 'sourceId') }
		remaining := contracts.context_reserve(left, encode(note).len, true)
		if remaining < 0 { break }
		left = remaining
		kept << json2.Any(note)
	}
	out['entries'] = kept.reverse()
	out['omittedEntries'] = total - kept.len
	return seal_packet(mut out, budget)!
}

pub fn with_tool_result(packet map[string]json2.Any, intent map[string]json2.Any, output string) !json2.Any {
	if str_field(packet, 'toolMode') != 'read' || 'toolResult' in packet || output.len !in 1 .. 16385 {
		return error('Invalid catalog continuation')
	}
	mut out := map[string]json2.Any{}
	for key, value in packet { out[key] = value }
	result := json2.Any({
		'id': json2.Any(str_field(intent, 'id'))
		'name': json2.Any(str_field(intent, 'name'))
		'arguments': json2.Any(str_field(intent, 'arguments'))
		'output': json2.Any(output)
	})
	limit := model.tool_call_limit(packet, 4)!
	if limit == 1 {
		out['toolResult'] = result
	} else {
		mut results := []json2.Any{}
		if 'toolResults' in packet {
			// A search can expand modelTools in this step. Validate the
			// entire sequence below, after appending that search result.
			previous := field(packet, 'toolResults')
			if previous !is []json2.Any || previous.as_array().len !in 1 .. limit {
				return error('Invalid catalog read history')
			}
			results = previous.as_array().clone()
		}
		results << result
		out['toolResults'] = results
	}
	model.read_result_ids(out, limit)!
	return seal_packet(mut out, 32768)!
}

fn seal_packet(mut out map[string]json2.Any, budget int) !json2.Any {
	// Scan the actual projection, including snippets, rule data and inherited
	// notes, before either the canvas or a model worker can receive it.
	if !outcome_matches('noCredentials', json2.Any(json2.null), json2.Any(out)) {
		return error('Vroom context may contain credentials')
	}
	out.delete('digest')
	out.delete('bytes')
	out['digest'] = digest(out)
	out['bytes'] = 0
	for _ in 0 .. 4 {
		size := encode(out).len
		if size > budget { return error('Context budget exceeded') }
		if size == field(out, 'bytes').int() { return out }
		out['bytes'] = size
	}
	return error('Failed to measure context')
}
