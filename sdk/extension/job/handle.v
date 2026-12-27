module job

import encoding.utf8
import json2

// Never send provider credentials here. id is the provider's job token.
// JSON text preserves conversion metadata, including number spellings.
// The reviewed worker selects the provider, independently of these fields.
pub struct Handle {
pub:
	id         string
	api        string
	model_id   string
	data       string
	expires_at i64
}

const invalid = 'Invalid deferred job handle'

fn label(s string) bool {
	return s.len in 1 .. 129 && s[0].is_alnum()
		&& s.bytes().all(it.is_alnum() || it in [`_`, `-`, `.`, `/`, `:`, `@`])
}

// Five fixed fields. Missing metadata is distinct from a JSON null.
pub fn (h Handle) fields() !map[string]json2.Any {
	if h.id.len !in 1 .. 1025 || h.id.trim_space() == '' || !utf8.validate_str(h.id)
		|| h.id.bytes().any(it < 32 || it == 127) || !label(h.model_id) || !label(h.api)
		|| h.data.len > 2048 || !utf8.validate_str(h.data) || h.data.contains_u8(0)
		|| h.expires_at < 0 || h.expires_at > 9007199254740991 {
		return error(invalid)
	}
	if h.data != '' {
		json2.decode[json2.Any](h.data, strict: true) or { return error(invalid) }
	}
	m := {
		'id':        json2.Any(h.id)
		'api':       h.api
		'modelId':   h.model_id
		'data':      h.data
		'expiresAt': h.expires_at
	}
	if json2.encode(m).len > 3500 { return error(invalid) }
	return m
}

// Call only after rejecting duplicate members and non-integer control tokens.
pub fn read(packet json2.Any) !Handle {
	if packet !is map[string]json2.Any { return error(invalid) }
	m := packet.as_map()
	if m.len != 5 { return error(invalid) }
	for key in ['id', 'api', 'modelId', 'data'] {
		if m[key]! !is string { return error(invalid) }
	}
	end := m['expiresAt']!
	if json2.encode(end) != end.i64().str() { return error(invalid) }
	h := Handle{
		id: m['id']!.str()
		api: m['api']!.str()
		model_id: m['modelId']!.str()
		data: m['data']!.str()
		expires_at: end.i64()
	}
	h.fields()!
	return h
}
