module durable

// Store one locally composed input and its receipt atomically. The raw
// commit endpoint retains its 64 KiB untrusted request limit. Here only
// typed, host-minted addresses enter the transaction. Model blocks can
// use the existing Durable record budget.
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field, valid_digest }
import json2

fn input_record(kind string, data map[string]json2.Any) json2.Any {
	return {
		'type':  json2.Any(kind)
		'value': data
	}
}

pub fn (s SqliteStore) append_input(seq i64, key string, section string, input json2.Any) !i64 {
	if input !is map[string]json2.Any { return error(invalid_commit) }
	entry := input.as_map()
	messages := field(entry, 'model')
	if messages !is []json2.Any { return error(invalid_commit) }
	typed := entry.len == 3 && str_field(entry, 'kind') == 'pi.harness.input'
		&& field(entry, 'data') is map[string]json2.Any
	mut preflight := JsonlBudget{}
	if !preflight.accepts(input, 0) || !contracts.mention_append(seq, valid_digest(key), typed,
		messages.as_array().len, section.len, encode(input).len) {
		return error(invalid_commit)
	}
	mut batch := []json2.Any{}
	if seq == 0 {
		batch << input_record('conversation', {
			'id': json2.Any(1)
		})
		batch << input_record('entry', {
			'id':             json2.Any(s.mint_id()!)
			'conversationId': 1
			'kind':           'pi.system'
			'model':          [json2.Any({
				'sections': json2.Any({
					'mentions': json2.Any(section)
				})
			})]
		})
	}
	id := s.mint_id()!
	batch << input_record('entry', {
		'id':             json2.Any(id)
		'conversationId': 1
		'kind':           'pi.harness.input'
		'data':           field(entry, 'data')
		'model':          field(entry, 'model')
	})
	batch << input_record('submission', {
		'id':             json2.Any(s.mint_id()!)
		'conversationId': 1
		'requestId':      key
		'status':         'done'
	})
	request := {
		'expectedSequence': json2.Any(seq)
		'batches':          json2.Any([json2.Any(batch)])
	}
	mut budget := JsonlBudget{}
	if !budget.accepts(request, 0) || encode(request).len > jsonl_max_line_bytes {
		return error(invalid_commit)
	}
	result := s.publish(request, ignore_memory_receipt)!
	if result.refused || result.receipts.len != 1 { return error(refused_commit) }
	return id
}
