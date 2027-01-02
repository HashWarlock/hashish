module roomregistry

// Pi config/formats.ts (MIT, docs/vroom/PI-LICENSE). Imports are plain
// JSON. Only the shared files accept a BOM, line comments and trailing
// commas. Quoted URLs, escapes and commas in arguments are untouched.
import encoding.utf8
import hashish.internal.model
import json2
import math

const key_file_limit = 1_048_576
const key_format_error = 'Invalid Vroom key settings'

fn key_json(text string, file bool) !json2.Any {
	if text.len > key_file_limit || !utf8.validate_str(text) { return error(key_format_error) }
	raw := if file { text.trim_string_left('\xef\xbb\xbf') } else { text }
	if file && raw.trim_space() == '' { return json2.Any(map[string]json2.Any{}) }
	mut bytes := raw.bytes()
	mut depth := 0
	mut quoted := false
	mut escape := false
	mut comment := false
	mut previous := -1
	for i, b in bytes {
		if comment {
			if b == 10 { comment = false } else { bytes[i] = 32 }
			continue
		}
		if quoted {
			if b < 32 { return error(key_format_error) }
			if escape { escape = false } else if b == `\\` { escape = true } else if b == `"` { quoted = false }
			continue
		}
		if b in [9, 10, 13, 32] { continue }
		if b < 32 { return error(key_format_error) }
		if file && b == `/` && i + 1 < bytes.len && bytes[i + 1] == `/` {
			comment = true
			bytes[i] = 32
			continue
		}
		if b == `"` {
			quoted = true
		} else if b in [`{`, `[`] {
			depth++
			if depth > 64 { return error(key_format_error) }
		} else if b in [`}`, `]`] {
			depth--
			if depth < 0 { return error(key_format_error) }
			if previous >= 0 && bytes[previous] == `,` {
				if !file { return error(key_format_error) }
				bytes[previous] = 32
			}
		}
		previous = i
	}
	if depth != 0 || quoted { return error(key_format_error) }
	clean := bytes.bytestr()
	value := model.parse_json(clean) or { return error(key_format_error) }
	if !model.unique_json_keys(clean, value) || !key_numbers_finite(value) {
		return error(key_format_error)
	}
	return value
}

fn key_numbers_finite(value json2.Any) bool {
	match value {
		f64 { return !math.is_inf(value, 0) && !math.is_nan(value) }
		[]json2.Any {
			for child in value { if !key_numbers_finite(child) { return false } }
		}
		map[string]json2.Any {
			for _, child in value { if !key_numbers_finite(child) { return false } }
		}
		else {}
	}
	return true
}

fn key_object(text string, file bool) !map[string]json2.Any {
	value := key_json(text, file)!
	if value !is map[string]json2.Any { return error(key_format_error) }
	mut rows := value.as_map().clone()
	rows.delete('$schema')
	return rows
}
