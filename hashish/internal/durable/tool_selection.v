module durable

import hashish.internal.chord
import hashish.internal.model { digest, field, sha, str_field, strings_any }
import json2

// A selection belongs to the authenticated agent and principal together.
// Keep it outside the shared entry, summary, message index and export.
fn tool_key(actor string) string {
	return 'model-tools-' + sha(actor)
}

fn saved_names(value json2.Any) ![]string {
	if value !is []json2.Any { return error('Invalid Vroom tool selection') }
	items := value.as_array()
	if items.len > 32 { return error('Invalid Vroom tool selection') }
	mut names := []string{cap: items.len}
	for item in items {
		if item !is string { return error('Invalid Vroom tool name') }
		if !valid_name(item) || item in names {
			return error('Invalid Vroom tool name')
		}
		names << item
	}
	return names
}

// A later search or clear must not alter an already queued request.
pub fn tool_names(root string, product string, actor string, id string, revision int) !(int, []string) {
	validate_scope(product)!
	validate_actor(actor)!
	validate_id(id)!
	key := tool_key(actor)
	keys := ['summary', key]
	snapshot := if revision == 0 {
		chord.select_docs(root, product, id, keys)!
	} else {
		chord.select_at(root, product, id, revision, keys)!
	}
	checked_summary(snapshot, product)!
	if key !in snapshot.docs { return snapshot.revision, []string{} }
	return snapshot.revision, saved_names(field(snapshot.docs, key))!
}

// Validate the untrusted request separately from the host-computed selection.
// The search result and names cannot be provided by the caller.
pub fn tool_request(args map[string]json2.Any) !(int, int) {
	validate_id(str_field(args, 'id'))!
	validate_id(str_field(args, 'requestId'))!
	revision := number(field(args, 'revision'))!
	if revision == 0 { return error('Expected a committed Vroom revision') }
	if str_field(args, 'action') == 'clear_tools' && args.len == 4 { return revision, 0 }
	limit := if 'limit' in args { number(field(args, 'limit'))! } else { 8 }
	if str_field(args, 'action') != 'tool_search' || args.len != 5 + int('limit' in args)
		|| !text_ok(str_field(args, 'query'), 500, false) || limit !in 1 .. 33 {
		return error('Expected a tool query up to 500 bytes and a limit from 1 to 32')
	}
	return revision, limit
}

// The receipt binds the original request and result. Retries against a
// different catalog cannot substitute a new match for the committed one.
pub fn save_tool_names(root string, product string, actor string, args map[string]json2.Any,
	names []string, result json2.Any, guard fn () !) !json2.Any {
	_, limit := tool_request(args)!
	if limit == 0 && names.len > 0 { return error('Cannot clear to a nonempty selection') }
	write_args := {
		'id':              field(args, 'id')
		'revision':        field(args, 'revision')
		'requestId':       field(args, 'requestId')
		'action':          field(args, 'action')
		'toolNames':       json2.Any(strings_any(names))
		'selectionDigest': json2.Any(digest(json2.Any({
			'request': json2.Any(args)
			'result':  result
		})))
	}
	saved := write_attempt(root, product, actor, write_args, str_field(args, 'action'), 0, guard)!
	guard()!
	if limit == 0 { return saved }
	mut reply := saved.as_map().clone()
	reply['result'] = result
	return reply
}
