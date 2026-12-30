module durable

import hashish.internal.model { encode, field, render, str_field }
import hashish.internal.schema
import json2

// Only the canonical form and the Chord identifier cross the boundary.
// Keep the cached validator and the schema vocabulary with document storage.
@[noinit]
pub struct RequestSchema {
	spec schema.CatalogSchema
pub:
	normal      string
	fingerprint string
}

pub fn request_schema(raw json2.Any) !RequestSchema {
	normal, compiled := request_shape(raw, 0)!
	text := render(normal, .canonical)
	return RequestSchema{ normal: text, fingerprint: doc_fingerprint(text), spec: schema.catalog_schema(encode(compiled))! }
}

pub fn (s RequestSchema) validate(kind string, value json2.Any) ! {
	spec := s.spec
	mut problems := []string{}
	spec.verify(spec.root, value, kind, mut problems)!
	if problems.len > 0 { return error('invalid/requestValue') }
}

// The wire representation of Chord oneOf uses an ordered array of
// literals. Validate a string union as an enum but keep the original
// representation when producing the cross-runtime schema label.
fn request_shape(raw json2.Any, depth int) !(json2.Any, json2.Any) {
	if depth > 32 || raw !is map[string]json2.Any { return error('invalid/requestSchema') }
	mut row := raw.as_map().clone()
	if choices := row['anyOf'] {
		if row.len != 1 || choices !is []json2.Any || choices.as_array().len !in 1 .. 257 {
			return error('invalid/requestSchema')
		}
		mut allowed := []json2.Any{}
		for entry in choices.as_array() {
			choice := entry.as_map()
			if choice.len != 2 || str_field(choice, 'type') != 'string' || field(choice, 'const') !is string {
				return error('invalid/requestSchema')
			}
			allowed << field(choice, 'const')
		}
		return raw, json2.Any({
			'type': json2.Any('string')
			'enum': allowed
		})
	}
	mut original := map[string]json2.Any{}
	if props := row['properties'] {
		if props !is map[string]json2.Any { return error('invalid/requestSchema') }
		mut checked := map[string]json2.Any{}
		for name, def in props.as_map() {
			normal, compiled := request_shape(def, depth + 1)!
			original[name] = normal
			checked[name] = compiled
		}
		row['properties'] = checked
	}
	compiled := doc_normal(json2.Any(row))!
	mut normal := compiled.as_map().clone()
	if 'properties' in row { normal['properties'] = original }
	return json2.Any(normal), compiled
}
