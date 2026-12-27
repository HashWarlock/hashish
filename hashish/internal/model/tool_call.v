module model

import encoding.utf8
import json2

// Control frames are never ordinary worker output. The engine alone may
// turn a proposal into a durable, lease-fenced read.
pub struct ModelToolCall {
	Error
pub:
	detail map[string]json2.Any
}

pub fn (_ ModelToolCall) msg() string {
	return 'Model requested a catalog read'
}

pub fn read_alias(name string) bool {
	return name.len in 1 .. 65 && name[0] >= `a` && name[0] <= `z`
		&& name.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [`_`, `-`])
}

fn read_call_id(id string) bool {
	return id.len in 1 .. 129 && id.bytes().all(it.is_alnum() || it in [`-`, `_`])
}

// All supported catalog arguments are flat strings or integers. Count
// separators before accepting the map so escape-equivalent duplicate keys
// and rounded fractions cannot change the meaning of an approved call.
pub fn read_arguments(call map[string]json2.Any) !map[string]json2.Any {
	id := str_field(call, 'id')
	raw := str_field(call, 'arguments')
	if !read_call_id(id)
		|| !read_alias(str_field(call, 'name')) || raw.len !in 1 .. 4097 || !utf8.validate_str(raw) {
		return error('Invalid catalog call')
	}
	value := parse_json(raw) or { return error('Invalid catalog arguments') }
	if value !is map[string]json2.Any || json_member_count(raw, true) != value.as_map().len {
		return error('Invalid catalog arguments')
	}
	return value.as_map()
}
