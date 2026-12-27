module model

import encoding.utf8
import hashish.internal.contracts
import json2

// Private worker progress. The host attaches the request id independently
// of the worker. No field here is a proposal, grant or usage receipt.
pub struct ToolPrefix {
pub:
	id        string
	name      string
	model     string
	arguments string
	frames    int
}

pub fn (p ToolPrefix) bound(id string, name string, model_name string) bool {
	return p.id == id && p.name == name && p.model == model_name
}

pub fn (p ToolPrefix) extend(id string, name string, model_name string, sequence int,
	delta string, approved bool) !ToolPrefix {
	if !contracts.argument_delta(approved, p.frames == 0 || p.bound(id, name, model_name),
		p.frames, sequence, p.arguments.len, delta.len) || !read_call_id(id) || !read_alias(name)
		|| !valid_model_id(model_name) || !utf8.validate_str(delta) {
		return error('Invalid tool argument delta')
	}
	return ToolPrefix{id, name, model_name, p.arguments + delta, p.frames + 1}
}

pub fn (p ToolPrefix) accepts(call map[string]json2.Any) bool {
	if p.frames == 0 { return true }
	matches := p.bound(str_field(call, 'id'), str_field(call, 'name'), str_field(call, 'model'))
	raw := str_field(call, 'arguments')
	_, complete := argument_snapshot(raw) or { return false }
	return contracts.argument_final(true, call.len == 6, matches, raw == p.arguments, complete)
}

const bad_prefix = 'Invalid tool argument prefix'

// Rebuild only at the 100 ms commit boundary or final validation, never
// on each character. Keep raw bytes separately for exact continuation.
// An unfinished scalar has no committed value until its delimiter arrives.
// An unfinished string contributes its last complete escape.
struct ArgumentReader {
	raw string
mut:
	at int
	finished bool
}

pub fn argument_snapshot(raw string) !(map[string]json2.Any, bool) {
	if raw.len !in 1 .. 4097 || !utf8.validate_str(raw) { return error(bad_prefix) }
	mut r := ArgumentReader{raw: raw}
	r.space()
	if r.at == raw.len { return map[string]json2.Any{}, false }
	if raw[r.at] != `{` { return error(bad_prefix) }
	value := r.container(1)!
	r.space()
	if r.at != raw.len { return error(bad_prefix) }
	return value.as_map(), r.finished
}

fn (mut r ArgumentReader) space() {
	for r.at < r.raw.len && r.raw[r.at] in [` `, `\t`, `\n`, `\r`] { r.at++ }
}

fn (mut r ArgumentReader) quoted() !(string, bool) {
	start := r.at
	r.at++
	mut end := r.at
	for r.at < r.raw.len {
		c := r.raw[r.at]
		r.at++
		if c == `"` {
			return json2.decode[string](r.raw[start..r.at], strict: true) or { return error(bad_prefix) }, true
		}
		if c < 32 { return error(bad_prefix) }
		if c == `\\` {
			if r.at == r.raw.len { break }
			escape := r.raw[r.at]
			r.at++
			if escape == `u` {
				for _ in 0 .. 4 {
					if r.at == r.raw.len {
						return json2.decode[string](r.raw[start..end] + '"', strict: true) or { return error(bad_prefix) }, false
					}
					if !r.raw[r.at].is_hex_digit() { return error(bad_prefix) }
					r.at++
				}
			}
		}
		end = r.at
	}
	return json2.decode[string](r.raw[start..end] + '"', strict: true) or { return error(bad_prefix) }, false
}

fn (mut r ArgumentReader) part(depth int) !(json2.Any, bool) {
	c := r.raw[r.at]
	if c == `{` || c == `[` { return r.container(depth + 1)!, true }
	if c == `"` {
		text, _ := r.quoted()!
		return json2.Any(text), true
	}
	start := r.at
	for r.at < r.raw.len && r.raw[r.at] !in [` `, `\t`, `\n`, `\r`, `,`, `]`, `}`] { r.at++ }
	if r.at == start { return error(bad_prefix) }
	token := r.raw[start..r.at]
	if r.at == r.raw.len {
		if 'true'.starts_with(token) || 'false'.starts_with(token) || 'null'.starts_with(token)
			|| token == '-' { return json2.Any(json2.null), false }
		// Complete a trailing decimal point or exponent solely to check
		// whether the token can still become a number.
		last := token[token.len - 1]
		check := if last in [`.`, `E`, `e`, `-`, `+`] { token + '0' } else { token }
		parse_json(check) or { return error(bad_prefix) }
		return json2.Any(json2.null), false
	}
	v := parse_json(token) or { return error(bad_prefix) }
	return v, true
}

fn (mut r ArgumentReader) container(depth int) !json2.Any {
	if depth > 32 { return error(bad_prefix) }
	object := r.raw[r.at] == `{`
	close := if object { u8(`}`) } else { u8(`]`) }
	r.at++
	mut fields := map[string]json2.Any{}
	mut values := []json2.Any{}
	mut comma := false
	for {
		r.space()
		if r.at == r.raw.len { break }
		if r.raw[r.at] == close {
			if comma { return error(bad_prefix) }
			r.at++
			if depth == 1 { r.finished = true }
			break
		}
		mut key := ''
		if object {
			if r.raw[r.at] != `"` { return error(bad_prefix) }
			name, closed := r.quoted()!
			if !closed { break }
			if name in fields { return error(bad_prefix) }
			key = name
			r.space()
			if r.at == r.raw.len { break }
			if r.raw[r.at] != `:` { return error(bad_prefix) }
			r.at++
			r.space()
			if r.at == r.raw.len { break }
		}
		v, present := r.part(depth)!
		if !present { break }
		if object { fields[key] = v } else { values << v }
		r.space()
		if r.at == r.raw.len { break }
		comma = r.raw[r.at] == `,`
		if comma { r.at++ } else if r.raw[r.at] != close { return error(bad_prefix) }
	}
	if object { return json2.Any(fields) }
	return json2.Any(values)
}
