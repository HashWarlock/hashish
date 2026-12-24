module toolsearch

import encoding.utf8
import hashish.internal.model { field, str_field }
import json2
import net.urllib
import strings

const max_schema_depth = 48
const max_schema_visits = 4096
const max_pointer_bytes = 4096

struct SchemaText {
	root json2.Any
mut:
	seen   map[string]bool
	text   strings.Builder
	visits int
	bytes  int
}

fn (mut s SchemaText) add(text string) ! {
	if text.len == 0 { return }
	if text.len > max_text_bytes - s.bytes || !utf8.validate_str(text) {
		return error('Invalid or excessive tool search text')
	}
	s.bytes += text.len
	if s.text.len > 0 { s.text.write_u8(` `) }
	s.text.write_string(text)
}

// Accept local object pointers only. Track the resolved path so aliases
// such as "#/defs/a" and "#/defs/%61" visit the definition just once.
fn (mut s SchemaText) resolve(ref string) ?json2.Any {
	if !ref.starts_with('#/') { return none }
	mut current := s.root
	mut path := strings.new_builder(ref.len)
	for part in ref[2..].split('/') {
		if part == '' { continue }
		value := current
		if value !is map[string]json2.Any { return none }
		decoded := urllib.path_unescape(part) or { return none }
		if !utf8.validate_str(decoded) { return none }
		key := decoded.replace('~1', '/').replace('~0', '~')
		current = value.as_map()[key] or { return none }
		path.write_string('/' + key.replace('~', '~0').replace('/', '~1'))
	}
	id := path.str()
	if id == '' || id in s.seen || current !is map[string]json2.Any { return none }
	s.seen[id] = true
	return current
}

fn (mut s SchemaText) walk(schema json2.Any, depth int) ! {
	s.visits++
	if depth > max_schema_depth || s.visits > max_schema_visits {
		return error('Tool search schema exceeds traversal limits')
	}
	if schema !is map[string]json2.Any { return }
	obj := schema.as_map()
	ref := str_field(obj, r'$ref')
	if ref.len > max_pointer_bytes || ref.len > max_text_bytes - s.bytes {
		return error('Excessive tool search reference')
	}
	if ref.len > 0 {
		s.bytes += ref.len
		if target := s.resolve(ref) { s.walk(target, depth + 1)! }
	}
	s.add(str_field(obj, 'description'))!
	properties := field(obj, 'properties')
	if properties is map[string]json2.Any {
		for name, property in properties {
			s.add(name)!
			s.walk(property, depth + 1)!
		}
	}
	if 'items' in obj { s.walk(field(obj, 'items'), depth + 1)! }
	for key in ['anyOf', 'oneOf', 'allOf'] {
		variants := field(obj, key)
		if variants is []json2.Any {
			for variant in variants {
				s.walk(variant, depth + 1)!
			}
		}
	}
}

fn search_text(tool Tool) !(string, int) {
	mut s := SchemaText{
		root: tool.parameters
		text: strings.new_builder(128)
	}
	s.add(tool.description)!
	s.walk(tool.parameters, 0)!
	return s.text.str(), s.bytes
}
