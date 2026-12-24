module durable

import hashish.internal.contracts
import hashish.internal.model { field, json_member_count, parse_json, str_field }
import json2

pub const jsonl_request_bytes = 65_536

// One request per file. Validate depth before decoding. Reject duplicate
// fields, including escaped aliases, and numeric forms that can round to
// another record's ID. Query identifiers are decimal integer tokens.
pub fn parse_jsonl_request(text string) !map[string]json2.Any {
	if text.len > jsonl_request_bytes { return error(jsonl_query_error) }
	count := jsonl_members(text, true) or { return error(jsonl_query_error) }
	if count > 32 || json_member_count(text, true) != count { return error(jsonl_query_error) }
	request := parse_json(text) or { return error(jsonl_query_error) }
	if request !is map[string]json2.Any { return error(jsonl_query_error) }
	mut budget := JsonlBudget{ values: 40, bytes: jsonl_request_bytes }
	if !budget.accepts(request, 0) || budget.members != count { return error(jsonl_query_error) }
	return request
}

fn query_id(data map[string]json2.Any, key string) !i64 {
	if !jsonl_integer(data, key, -jsonl_safe_max) { return error(jsonl_query_error) }
	return field(data, key).i64()
}

fn query_optional_id(data map[string]json2.Any, key string, fallback i64) !i64 {
	if key !in data { return fallback }
	return query_id(data, key)!
}

fn query_object(data map[string]json2.Any, key string) !map[string]json2.Any {
	value := field(data, key)
	if value !is map[string]json2.Any { return error(jsonl_query_error) }
	return value
}

fn query_keys(data map[string]json2.Any, allowed []string) ! {
	for key, _ in data {
		if key !in allowed { return error(jsonl_query_error) }
	}
}

fn query_at(data map[string]json2.Any) !i64 {
	if str_field(data, 'at') == 'current' { return -1 }
	if !jsonl_integer(data, 'at', 0) { return error(jsonl_query_error) }
	return field(data, 'at').i64()
}

fn query_document_scope(data map[string]json2.Any) ! {
	scope := query_object(data, 'scope')!
	kind := str_field(scope, 'kind')
	match kind {
		'session' { query_keys(scope, ['kind'])! }
		'conversation', 'task' {
			query_keys(scope, ['kind', kind + 'Id'])!
			query_id(scope, kind + 'Id')!
		}
		else { return error(jsonl_query_error) }
	}
}

fn query_order(data map[string]json2.Any) !int {
	if 'order' !in data { return -1 }
	return match str_field(data, 'order') {
		'ascending' { 0 }
		'descending' { 1 }
		else { return error(jsonl_cursor_error) }
	}
}

struct JsonlScan {
	query map[string]json2.Any
	limit int
	desc  bool
	after i64
}

fn scan_request(op string, request map[string]json2.Any) !JsonlScan {
	query_keys(request, ['op', 'query', 'limit', 'cursor'])!
	query := query_object(request, 'query')!
	limit := query_id(request, 'limit')!
	if limit < 1 || limit > 256 { return error(jsonl_query_error) }
	match op {
		'scanConversations' {
			query_keys(query, ['order', 'ownerTaskId', 'ownerConversationId'])!
		}
		'scanEntries' {
			query_keys(query, ['order', 'conversationId', 'minEntryId', 'maxEntryId'])!
			if 'conversationId' !in query { return error(jsonl_query_error) }
		}
		'scanTasks' {
			query_keys(query, ['order', 'conversationId', 'kind', 'status', 'abortRequested', 'background'])!
			if 'status' in query && str_field(query, 'status') !in ['pending', 'running', 'waiting',
				'sleeping', 'completing', 'terminal'] { return error(jsonl_query_error) }
		}
		'scanSubmissions' {
			query_keys(query, ['order', 'conversationId', 'status'])!
			if 'status' in query && str_field(query, 'status') !in ['queued', 'placed', 'done', 'unanswered'] {
				return error(jsonl_query_error)
			}
		}
		'scanDocuments' {
			query_keys(query, ['scope', 'kind', 'at'])!
			query_document_scope(query)!
			query_at(query)!
		}
		else { return error(jsonl_query_error) }
	}
	for key, value in query {
		if key.ends_with('Id') { query_id(query, key)! }
		if key in ['background', 'abortRequested'] && value !is bool { return error(jsonl_query_error) }
		if key == 'kind' && value !is string { return error(jsonl_query_error) }
	}
	continuing := 'cursor' in request
	cursor := if continuing { query_object(request, 'cursor')! } else { map[string]json2.Any{} }
	query_keys(cursor, ['order', 'after'])!
	// The document API only reads an optional after-ID. It has no order
	// argument and traverses the scope index in ascending order.
	if op == 'scanDocuments' {
		return JsonlScan{
			query: query
			limit: int(limit)
			after: query_optional_id(cursor, 'after', jsonl_first)!
		}
	}
	direction := contracts.jsonl_scan_direction(query_order(query)!, query_order(cursor)!,
		continuing, if op == 'scanEntries' { 1 } else { 0 })
	if direction < 0 { return error(jsonl_cursor_error) }
	after := if continuing {
		query_id(cursor, 'after')!
	} else if direction == 1 {
		jsonl_last
	} else {
		jsonl_first
	}
	return JsonlScan{
		query: query
		limit: int(limit)
		desc: direction == 1
		after: after
	}
}
