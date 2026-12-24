module model

import encoding.utf8
import hashish.internal.contracts
import json2

// Preserve earlier positions, including temporarily unavailable names.
// Both live offers and durable private selections use the same load order.
pub fn loaded_tool_names(previous []string, matches []string) []string {
	mut list := previous.clone()
	mut present := map[string]bool{}
	for name in previous { present[name] = true }
	for name in matches {
		if name !in present {
			list << name
			present[name] = true
		}
	}
	return list
}

// Search is a separate, per-prompt grant. Neither a saved selection nor
// enabling ordinary reads authorizes discovery of any other alias.
pub fn discovery_requested(request map[string]json2.Any) !bool {
	if 'allowToolSearch' !in request && 'toolSearchDigest' !in request && 'saveToolMatches' !in request
		&& 'includeSavedTools' !in request {
		return false
	}
	mut approvals := ['allowToolSearch', 'includeTools', 'allowToolCalls']
	if 'includeSavedTools' in request { approvals << 'includeSavedTools' }
	if 'saveToolMatches' in request { approvals << 'saveToolMatches' }
	for key in approvals {
		consent := field(request, key)
		if !(consent is bool && consent) {
			return error('Expected explicit catalog tool discovery approval')
		}
	}
	if tool_call_limit(request, 4)! < 2 || !valid_digest(str_field(request, 'toolSearchDigest')) {
		return error('Expected explicit catalog tool discovery approval')
	}
	return true
}

// read_arguments has checked for duplicate members and non-integer tokens.
pub fn discovery_arguments(args map[string]json2.Any) !int {
	query := str_field(args, 'query')
	mut limit := 8
	if raw := args['limit'] {
		if encode(raw) !in ['1', '2', '3', '4', '5', '6', '7', '8'] {
			return error('Invalid catalog tool search limit')
		}
		limit = raw.int()
	}
	if args.len != 1 + int('limit' in args) || !contracts.discovery_query(query.len, limit)
		|| !utf8.validate_str(query) || query.trim_space() == ''
		|| query.bytes().any(it < 32 || it == 127) || query.contains('\u0085')
		|| query.contains('\u2028') || query.contains('\u2029') {
		return error('Invalid catalog tool search')
	}
	return limit
}

// The host derives the saved prefix at the admitted revision. Reject
// arbitrary wire counts before using one as an array index.
pub fn initial_tool_count(packet map[string]json2.Any) !int {
	if 'initialToolCount' !in packet { return 0 }
	n := encode(field(packet, 'initialToolCount'))
	if 'toolSearchDigest' !in packet || n.len !in 1 .. 3 || !n.bytes().all(it.is_digit())
		|| n.int() !in 1 .. 32 {
		return error('Invalid initial catalog tool count')
	}
	return n.int()
}

fn check_discovery_packet(packet map[string]json2.Any, limit int) !int {
	offers := field(packet, 'modelTools')
	if limit < 2 || !valid_digest(str_field(packet, 'toolSearchDigest'))
		|| offers !is []json2.Any || offers.as_array().len !in 1 .. 33 {
		return error('Invalid discovery packet')
	}
	mut seen := map[string]bool{}
	for index, offer in offers.as_array() {
		name := str_field(offer.as_map(), 'name')
		if !read_alias(name) || name in seen || (index == 0) != (name == 'tool_search') {
			return error('Invalid catalog search offer')
		}
		seen[name] = true
	}
	count := initial_tool_count(packet)!
	if !contracts.discovery_prefix('initialToolCount' in packet, count, seen.len, 'toolResults' !in packet) {
		return error('Unexpected initial catalog tools')
	}
	return count
}
