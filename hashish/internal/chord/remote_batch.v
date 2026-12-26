module chord

import json2

// Small HTTP envelope around protocol 5 text frames. Parsing the original
// bytes here catches duplicate fields before decoding can collapse them.
// Only unsigned decimal numbers occur in this read-only contract. Reject
// fractional or exponential spellings before conversion to IEEE-754.
pub struct LinkBatch {
pub:
	sequence i64
	frames   []LinkFrame
}

pub fn decode_link_batch(data string) !LinkBatch {
	if data.len == 0 || data.len > 8192 { return error('Invalid link batch') }
	mut quoted := false
	mut escaped := false
	for c in data {
		if escaped {
			escaped = false
		} else if c == `"` {
			quoted = !quoted
		} else if quoted {
			escaped = c == `\\`
		} else if c in [`-`, `+`, `.`, `e`, `E`] {
			return error('Invalid link number')
		}
	}
	raw := link_parse(data.bytes())!
	if raw !is map[string]json2.Any || raw.as_map().len != 2 {
		return error('Invalid link batch')
	}
	m := raw.as_map()
	sequence := m['sequence'] or { return error('Missing link sequence') }
	items := m['frames'] or { return error('Missing link frames') }
	if !link_integer(sequence, 0) || items !is []json2.Any || items.as_array().len > 16 {
		return error('Invalid link batch')
	}
	mut frames := []LinkFrame{}
	for value in items.as_array() {
		if value !is []json2.Any { return error('Invalid link frame') }
		frame := LinkFrame{tuple: value.as_array()}
		validate_frame(frame)!
		frames << frame
	}
	return LinkBatch{sequence.i64(), frames}
}
