module model

import json2

// Only use this on strict, already decoded JSON. A raw separator count
// includes keys the decoder collapsed, even when the spelling is escaped.
pub fn json_member_count(raw string, integer_tokens bool) int {
	mut fields := 0
	mut quoted := false
	mut escaped := false
	for i, c in raw {
		if escaped {
			escaped = false
		} else if c == `"` {
			quoted = !quoted
		} else if quoted {
			escaped = c == `\\`
		} else if integer_tokens && (c == `.` || (c in [`e`, `E`] && i > 0 && raw[i - 1].is_digit())) {
			// json2 decodes numbers through f64. A rounded decimal or
			// exponent must never become an HTTP status.
			return -1
		} else if c == `:` {
			fields++
		}
	}
	return fields
}

fn decoded_member_count(value json2.Any) int {
	mut total := 0
	match value {
		map[string]json2.Any {
			total += value.len
			for _, child in value { total += decoded_member_count(child) }
		}
		[]json2.Any {
			for child in value { total += decoded_member_count(child) }
		}
		else {}
	}
	return total
}

pub fn unique_json_keys(text string, value json2.Any) bool {
	return json_member_count(text, false) == decoded_member_count(value)
}

// Consent travels in an integer-only generation request. Inspect the
// original envelope because decoding can hide repeated members or round
// a fractional budget to an approved integer.
pub fn valid_read_consent(text string, value json2.Any, args map[string]json2.Any) bool {
	return ('allowToolCalls' !in args && 'retainToolResults' !in args && 'toolCallLimit' !in args
		&& 'allowToolSearch' !in args && 'toolSearchDigest' !in args && 'saveToolMatches' !in args
		&& 'includeSavedTools' !in args && 'allowDraftRetry' !in args && 'autoCompact' !in args && 'overflowTaskId' !in args
		&& str_field(args, 'action') !in ['draft_summary', 'cancel_summary'])
		|| json_member_count(text, true) == decoded_member_count(value)
}
