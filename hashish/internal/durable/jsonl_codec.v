module durable

// Pi packages/durable/src/storage/jsonl/storage.ts, format 1.
// See docs/vroom/PI-LICENSE. This codec checks individual records. The
// storage layer must verify sequences, references and ownership separately.
import encoding.utf8
import hashish.internal.model { encode, field, parse_json, str_field }
import hashish.internal.schema { schema_integer }
import json2
import math
import time

pub const jsonl_max_line_bytes = 4_194_304
const jsonl_max_values = 65_536
const jsonl_max_depth = 64
const jsonl_safe_max = i64(9_007_199_254_740_991)
const jsonl_invalid = 'Invalid Durable JSONL record'

// Check depth and bound the number of tokens before allocating the tree.
// Count every unquoted colon, including members overwritten during decode.
fn jsonl_members(line string, multiline bool) !int {
	return json_members_bounded(line, multiline, jsonl_max_line_bytes)
}

fn json_members_bounded(line string, multiline bool, limit int) !int {
	if line.len == 0 || line.len > limit || !utf8.validate_str(line) {
		return error(jsonl_invalid)
	}
	mut depth := 0
	mut quoted := false
	mut escaped := false
	mut members := 0
	mut punctuation := 0
	for c in line {
		if c < 32 && (quoted || (c !in [`\r`, `\t`] && !(multiline && c == `\n`))) { return error(jsonl_invalid) }
		if escaped {
			escaped = false
		} else if c == `"` {
			quoted = !quoted
		} else if quoted {
			escaped = c == `\\`
		} else if c in [`[`, `{`] {
			depth++
			punctuation++
			if depth > jsonl_max_depth { return error(jsonl_invalid) }
		} else if c in [`]`, `}`] {
			depth--
			if depth < 0 { return error(jsonl_invalid) }
		} else if c == `:` {
			members++
		} else if c == `,` {
			punctuation++
		}
		if members > jsonl_max_values || punctuation > 2 * jsonl_max_values {
			return error(jsonl_invalid)
		}
	}
	if depth != 0 || quoted { return error(jsonl_invalid) }
	return members
}

// Also run on native values before serialization. Otherwise invalid numbers
// could silently become null, and dates could be converted to text.
struct JsonlBudget {
mut:
	values  int = jsonl_max_values
	bytes   int = jsonl_max_line_bytes
	members int
}

fn (mut b JsonlBudget) text(s string) bool {
	if s.len > b.bytes || !utf8.validate_str(s) { return false }
	b.bytes -= s.len
	return true
}

fn (mut b JsonlBudget) accepts(v json2.Any, depth int) bool {
	if b.values <= 0 { return false }
	b.values--
	match v {
		string { return b.text(v) }
		time.Time { return false }
		f32, f64 { return !math.is_nan(v.f64()) && !math.is_inf(v.f64(), 0) }
		map[string]json2.Any {
			if depth >= jsonl_max_depth || v.len > b.values { return false }
			b.members += v.len
			for key, child in v {
				if !b.text(key) || !b.accepts(child, depth + 1) { return false }
			}
		}
		[]json2.Any {
			if depth >= jsonl_max_depth || v.len > b.values { return false }
			for child in v {
				if !b.accepts(child, depth + 1) { return false }
			}
		}
		else {}
	}
	return true
}

fn jsonl_integer(record map[string]json2.Any, key string, minimum i64) bool {
	value, status := schema_integer(field(record, key))
	return status == 0 && value >= minimum && value <= jsonl_safe_max
}

fn jsonl_identity(record json2.Any) bool {
	if record !is map[string]json2.Any { return false }
	return jsonl_integer(record, 'id', -jsonl_safe_max)
}

fn jsonl_task(record json2.Any, terminal bool) bool {
	if !jsonl_identity(record) { return false }
	state := field(record.as_map(), 'state')
	if state !is map[string]json2.Any { return false }
	return (str_field(state, 'status') == 'terminal') == terminal
}

fn jsonl_operation(write json2.Any) bool {
	if write !is map[string]json2.Any { return false }
	return match str_field(write, 'type') {
		'conversation', 'entry', 'submission' { jsonl_identity(field(write, 'value')) }
		'task' { jsonl_task(field(write, 'value'), true) }
		'document.retire' { jsonl_identity(write) }
		'task.sidecar', 'document.change' {
			jsonl_identity(write) && jsonl_integer(write, 'ordinal', 0)
		}
		'document.create' {
			jsonl_identity(field(write, 'record')) && jsonl_integer(write, 'ordinal', 0)
		}
		else { false }
	}
}

fn jsonl_content(content json2.Any) bool {
	if content !is map[string]json2.Any { return false }
	if !jsonl_integer(content, 'version', 1) { return false }
	return match str_field(content, 'kind') {
		'base' { field(content, 'value') is map[string]json2.Any }
		'delta' { field(content, 'ops') is []json2.Any }
		else { false }
	}
}

fn jsonl_payload(payload json2.Any) bool {
	if payload !is map[string]json2.Any { return false }
	return match str_field(payload, 'type') {
		'task' { jsonl_task(field(payload, 'value'), false) }
		'document' { jsonl_identity(payload) && jsonl_content(field(payload, 'content')) }
		else { false }
	}
}

fn jsonl_shape(record map[string]json2.Any) bool {
	format, status := schema_integer(field(record, 'format'))
	if status != 0 || format != 1 || !jsonl_integer(record, 'seq', 1) { return false }
	match str_field(record, 'type') {
		'commit' {
			writes := field(record, 'writes')
			if writes !is []json2.Any { return false }
			for write in writes {
				if !jsonl_operation(write) { return false }
			}
			return true
		}
		'record' {
			return jsonl_integer(record, 'ordinal', 0) && jsonl_payload(field(record, 'payload'))
		}
		else { return false }
	}
}

fn jsonl_decode_counted(line string, kind string) !(map[string]json2.Any, int) {
	members := jsonl_members(line, false)!
	value := parse_json(line) or { return error(jsonl_invalid) }
	if value !is map[string]json2.Any { return error(jsonl_invalid) }
	mut budget := JsonlBudget{}
	if !budget.accepts(value, 0) || budget.members != members || str_field(value, 'type') != kind
		|| !jsonl_shape(value) {
		return error(jsonl_invalid)
	}
	return value, jsonl_max_values - budget.values
}

fn jsonl_decode(line string, kind string) !map[string]json2.Any {
	value, _ := jsonl_decode_counted(line, kind)!
	return value
}

// Read one complete marker without its LF. Pi rebuilds the four envelope
// fields in this order and preserves the contents of each accepted write.
pub fn jsonl_marker(line string) !map[string]json2.Any {
	marker := jsonl_decode(line, 'commit')!
	return {
		'format': json2.Any(1)
		'type':   json2.Any('commit')
		'seq':    field(marker, 'seq')
		'writes': field(marker, 'writes')
	}
}

// Read one complete sidecar record without its LF. Unlike a marker,
// a parsed sidecar retains optional application fields on its envelope.
pub fn jsonl_sidecar(line string) !map[string]json2.Any {
	return jsonl_decode(line, 'record')!
}

// The returned line includes exactly one LF, excluded from the byte limit.
pub fn jsonl_line(record map[string]json2.Any) !string {
	mut budget := JsonlBudget{}
	if !budget.accepts(record, 0) || !jsonl_shape(record) { return error(jsonl_invalid) }
	line := encode(record)
	if line.len > jsonl_max_line_bytes { return error(jsonl_invalid) }
	return line + '\n'
}
