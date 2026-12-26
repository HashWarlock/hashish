module durable

import hashish.internal.model { field, json_member_count, parse_json, str_field }
import json2

fn ignore_memory_receipt(_ int, _ i64) {}

fn (result MemoryCommit) response() json2.Any {
	mut receipts := []json2.Any{cap: result.receipts.len}
	for i, seq in result.receipts {
		receipts << json2.Any([json2.Any(i), json2.Any(seq)])
	}
	return {
		'kind': json2.Any(if result.refused { 'refused' } else { 'stored' })
		'stored': result.receipts.len
		'receipts': json2.Any(receipts)
	}
}

// One bounded, strict request. Keep the query selector limits used by
// query-store, while allowing fractional data inside document bodies.
pub fn (mut s MemoryStorage) exchange(text string) !json2.Any {
	return s.dispatch_request(text) or {
		// Once a staged session fails, its accepted prefix can never
		// reach publication, even if a native caller ignores the error.
		if s.journal != none { s.close() }
		return error(memory_refusal)
	}
}

fn (mut s MemoryStorage) dispatch_request(text string) !json2.Any {
	if s.sealed { return error(memory_refusal) }
	request, count, used := parse_memory_frame(text)!
	op := str_field(request, 'op')
	match op {
		'mintId', 'close', 'discard', 'apply' {
			query_keys(request, ['op'])!
			if op == 'mintId' { return json2.Any(s.mint_id()!) }
			if op == 'apply' { return json2.Any(s.apply()!) }
			if op == 'discard' { s.discard()! } else { s.close() }
			return json2.null
		}
		'publish' {
			query_keys(request, ['op', 'expectedSequence'])!
			if json_member_count(text, true) != count { return error(memory_refusal) }
			return s.seal(query_id(request, 'expectedSequence')!)!
		}
		'prepareCommit' {
			query_keys(request, ['op', 'writes', 'seq'])!
			check_commit_numbers(text, 3)!
			writes := field(request, 'writes')
			if writes !is []json2.Any { return error(memory_refusal) }
			mut seq := ?i64(none)
			if 'seq' in request { seq = query_id(request, 'seq')! }
			prepared := s.prepare_commit(writes.as_array(), seq)!
			return {
				'seq': json2.Any(prepared.seq)
				'writes': json2.Any(prepared.writes)
			}
		}
		'commit' {
			query_keys(request, ['op', 'batches'])!
			check_commit_numbers(text, 4)!
			batches := field(request, 'batches')
			if batches !is []json2.Any { return error(memory_refusal) }
			groups := batches.as_array()
			if groups.len > 64 { return error(memory_refusal) }
			mut typed := [][]json2.Any{cap: groups.len}
			for group in groups {
				if group !is []json2.Any { return error(memory_refusal) }
				typed << group.as_array()
			}
			result := s.commit(typed, ignore_memory_receipt)!
			return result.response()
		}
		else {
			if count > 32 || used > 40
				|| json_member_count(text, true) != count { return error(memory_refusal) }
			return s.query(request)!
		}
	}
}

fn parse_memory_frame(text string) !(map[string]json2.Any, int, int) {
	if text.len > jsonl_request_bytes { return error(memory_refusal) }
	count := jsonl_members(text, true) or { return error(memory_refusal) }
	raw := parse_json(text) or { return error(memory_refusal) }
	if raw !is map[string]json2.Any { return error(memory_refusal) }
	mut budget := JsonlBudget{ bytes: jsonl_request_bytes }
	if !budget.accepts(raw, 0) || budget.members != count { return error(memory_refusal) }
	request := raw.as_map()
	return request, count, jsonl_max_values - budget.values
}
