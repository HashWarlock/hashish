module model

import hashish.internal.contracts
import json2

// Absence always retains the original one-read protocol, regardless of the
// approved worker ceiling. Never narrow an untrusted number before checking it.
pub fn tool_call_limit(source map[string]json2.Any, approved int) !int {
	mut requested := 1
	if value := source['toolCallLimit'] {
		match value {
			i8, i16, i32, int, i64, u8, u16, u32, u64, f32, f64 {
				if value.f64() !in [2.0, 3.0, 4.0] {
					return error('Expected a catalog read limit from 2 to 4')
				}
				requested = value.int()
			}
			else { return error('Expected a numeric catalog read limit') }
		}
	}
	if !contracts.read_budget(approved, requested) {
		return error('Catalog read limit exceeds provider approval')
	}
	return requested
}

// Each continuation is rebuilt from host results. Validate the sequence
// before sending it and before admitting a new provider call.
pub fn read_result_ids(packet map[string]json2.Any, limit int) ![]string {
	if 'toolSearchDigest' in packet { check_discovery_packet(packet, limit)! }
	mut ids := []string{}
	if 'toolResult' in packet && limit > 1 { return error('Mixed catalog protocols') }
	if 'toolResults' !in packet { return ids }
	results := field(packet, 'toolResults')
	if limit == 1 || results !is []json2.Any || results.as_array().len < 1 || results.as_array().len > limit {
		return error('Unexpected catalog results')
	}
	for item in results.as_array() {
		row := item.as_map()
		id := str_field(row, 'id')
		if item !is map[string]json2.Any || row.len != 4 || id in ids
			|| str_field(row, 'output').len !in 1 .. 16385
			|| !field(packet, 'modelTools').as_array().any(str_field(it.as_map(), 'name') == str_field(row, 'name')) {
			return error('Invalid catalog result')
		}
		args := read_arguments(row)!
		if 'toolSearchDigest' in packet && str_field(row, 'name') == 'tool_search' {
			discovery_arguments(args)!
		}
		ids << id
	}
	return ids
}
