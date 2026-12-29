module roommodels

import encoding.base64
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, str_field }
import hashish.internal.roomimages
import json2

fn label(s string) bool {
	return s.len in 1 .. 129 && s.bytes().all(it.is_alnum() || it in [45, 46, 58, 95])
}

fn optional_text(a map[string]json2.Any, k string, limit int) bool {
	if k !in a { return true }
	s := field(a, k)
	return s is string && s.runes().len <= limit
}

fn file_stem(name string) bool {
	return name.len in 1 .. 101 && (name[0].is_alnum() || name[0] == 95)
		&& name.bytes().all(it.is_alnum() || it in [45, 46, 95])
}

fn picture(block map[string]json2.Any) ![]u8 {
	mime := str_field(block, 'mimeType')
	encoded := str_field(block, 'data')
	if mime.len !in 7 .. 101 || !mime.starts_with('image/')
		|| !mime[6..].bytes().all(it.is_alnum() || it in [43, 45, 46])
		|| encoded.len !in 4 .. 27962029 {
		return error(invalid)
	}
	data := base64.decode_strict(encoded) or { return error(invalid) }
	if base64.encode(data) != encoded { return error(invalid) }
	if mime in ['image/png', 'image/jpeg', 'image/gif', 'image/webp', 'image/bmp']
		&& !roomimages.matches_header(data, mime) {
		return error(invalid)
	}
	return data
}

fn valid_questions(value json2.Any) bool {
	if value !is map[string]json2.Any || value.as_map().len == 0 { return false }
	for _, question in value.as_map() {
		if question !is map[string]json2.Any { return false }
		if question.len != 3 || field(question, 'instructions') !is string { return false }
		criteria := field(question, 'criteria')
		match str_field(question, 'type') {
			'choice' {
				if criteria !is map[string]json2.Any { return false }
				if criteria.len == 0
					|| !criteria.values().all(it is string) {
					return false
				}
			}
			'bool' {
				if criteria !is map[string]json2.Any { return false }
				if criteria.len != 2
					|| field(criteria, 'true') !is string || field(criteria, 'false') !is string {
					return false
				}
			}
			'score' {
				if criteria !is []json2.Any { return false }
				if criteria.len == 0 || !criteria.all(it is string) {
					return false
				}
			}
			else { return false }
		}
	}
	return true
}

fn blocks_of(op int, a map[string]json2.Any) []json2.Any {
	if op == 2 && 'images' !in a { return []json2.Any{} }
	return field(a, if op == 2 { 'images' } else { 'input' }).as_array()
}

fn compatible_input(op int, a map[string]json2.Any, modes []string) bool {
	blocks := blocks_of(op, a)
	pictures := blocks.filter(str_field(it.as_map(), 'type') == 'image').len
	return contracts.model_call_input(op, blocks.len, pictures, 'image' in modes)
		&& (pictures == blocks.len || 'text' in modes)
}

fn valid_request(op int, a map[string]json2.Any) bool {
	if !label(str_field(a, 'provider')) || !model.valid_model_id(str_field(a, 'model')) {
		return false
	}
	if op == 2 {
		if a.keys().any(it !in ['provider', 'model', 'state', 'questions', 'images'])
			|| field(a, 'state') !is map[string]json2.Any || !valid_questions(field(a, 'questions'))
			|| ('images' in a && field(a, 'images') !is []json2.Any) {
			return false
		}
	} else {
		if a.keys().any(it !in ['provider', 'model', 'input', 'aspectRatio', 'size', 'name'])
			|| field(a, 'input') !is []json2.Any || !optional_text(a, 'size', 20)
			|| !optional_text(a, 'aspectRatio', 20) || ('name' in a && !file_stem(str_field(a, 'name'))) {
			return false
		}
	}
	blocks := blocks_of(op, a)
	if blocks.len > 32 { return false }
	for b in blocks {
		if b !is map[string]json2.Any { return false }
		match str_field(b, 'type') {
			'text' {
				if op != 3 || b.len != 2 || field(b, 'text') !is string { return false }
			}
			'image' {
				if b.len != 3 { return false }
				picture(b) or { return false }
			}
			else { return false }
		}
	}
	return compatible_input(op, a, ['text', 'image'])
}

fn accepts(op int, args json2.Any, thing string) bool {
	if args !is map[string]json2.Any || !durable.bounded_code_payload(args) { return false }
	a := args.as_map()
	match op {
		1 {
			return a.keys().all(it in ['type', 'query']) && str_field(a, 'type') in [
				'classifier',
				'image',
			]
				&& optional_text(a, 'query', 200)
		}
		2, 3 { return valid_request(op, a) }
		4 { return a.len == 1 && str_field(a, 'thing') == thing }
		5 {
			return a.len == 3 && str_field(a, 'thing') == thing && str_field(a, 'tool') in switches
				&& field(a, 'on') is bool
		}
		6 {
			if a.keys().any(it !in ['disabled', 'workspace']) || ('workspace' in a
				&& !label(str_field(a, 'workspace'))) {
				return false
			}
			if 'disabled' !in a { return true }
			off := field(a, 'disabled')
			if off !is []json2.Any || off.as_array().len > 256 { return false }
			for item in off.as_array() {
				if item !is string || item.str() !in switches { return false }
			}
			return true
		}
		else { return false }
	}
}
