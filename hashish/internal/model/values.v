module model

import crypto.sha256
import hashish.internal.contracts
import json2
import strings

pub const version = '0.3.0'

pub struct Graph {
pub mut:
	nodes  []Node
	edges  []Edge
	digest string
}

pub struct Node {
pub mut:
	id     string
	kind   string
	title  string
	data   json2.Any
	source string
	hash   string
}

pub struct Edge {
pub mut:
	from     string
	relation string
	to       string
}

pub fn node_value(node Node) json2.Any {
	mut result := {
		'id':     json2.Any(node.id)
		'kind':   json2.Any(node.kind)
		'title':  json2.Any(node.title)
		'data':   node.data
		'source': json2.Any(node.source)
	}
	if node.hash != '' {
		result['hash'] = node.hash
	}
	return result
}

pub fn edge_value(edge Edge) json2.Any {
	return {
		'from':     json2.Any(edge.from)
		'relation': json2.Any(edge.relation)
		'to':       json2.Any(edge.to)
	}
}

pub fn parse_json(text string) !json2.Any {
	return json2.decode[json2.Any](text, strict: true)!
}

pub fn field(obj map[string]json2.Any, key string) json2.Any {
	return obj[key] or { json2.Any(json2.null) }
}

pub fn str_field(obj map[string]json2.Any, key string) string {
	value := field(obj, key)
	return if value is string { value } else { '' }
}

pub fn strings_any(items []string) []json2.Any {
	return items.map(json2.Any(it))
}

pub fn sha(text string) string {
	return 'sha256:' + sha256.hexhash(text)
}

pub fn key_order(a &string, b &string) int {
	for i in 0 .. int_min(a.len, b.len) {
		if (*a)[i] != (*b)[i] {
			return contracts.json_key_delta((*a)[i], (*b)[i])
		}
	}
	return a.len - b.len
}

pub fn sorted_keys(keys []string) []string {
	mut result := keys.clone()
	result.sort_with_compare(key_order)
	return result
}

pub enum JsonStyle {
	compact
	pretty
	canonical
}

// Preserve source order for full-text snippets and generated files. Only
// content hashes sort keys. json2.encode sorts all map keys by default.
fn write_json(mut out strings.Builder, value json2.Any, style JsonStyle, level int) {
	multiline := style == .pretty
	match value {
		map[string]json2.Any {
			out.write_u8(`{`)
			keys := if style == .canonical { sorted_keys(value.keys()) } else { value.keys() }
			for i, key in keys {
				if i != 0 { out.write_u8(`,`) }
				if multiline { out.write_string('\n' + '  '.repeat(level + 1)) }
				out.write_string(json2.encode(key))
				out.write_string(if multiline { ': ' } else { ':' })
				write_json(mut out, field(value, key), style, level + 1)
			}
			if multiline && keys.len != 0 { out.write_string('\n' + '  '.repeat(level)) }
			out.write_u8(`}`)
		}
		[]json2.Any {
			out.write_u8(`[`)
			for i, item in value.as_array() {
				if i != 0 { out.write_u8(`,`) }
				if multiline { out.write_string('\n' + '  '.repeat(level + 1)) }
				write_json(mut out, item, style, level + 1)
			}
			if multiline && value.len != 0 { out.write_string('\n' + '  '.repeat(level)) }
			out.write_u8(`]`)
		}
		else { out.write_string(json2.encode(value)) }
	}
}

pub fn render(value json2.Any, style JsonStyle) string {
	mut out := strings.new_builder(256)
	write_json(mut out, value, style, 0)
	return out.str()
}

pub fn encode(value json2.Any) string {
	return render(value, .compact)
}

pub fn pretty(value json2.Any) string {
	return render(value, .pretty) + '\n'
}

pub fn digest(value json2.Any) string {
	return sha(render(value, .canonical))
}

pub fn string_list(obj map[string]json2.Any, name string) []string {
	if name !in obj { return []string{} }
	return field(obj, name).as_array().map(it.str())
}

// Optional registry objects have no entries when absent. Converting json2.null
// with as_map() would synthesize a single entry named "0".
pub fn registry_entries(registry map[string]json2.Any, key string) map[string]json2.Any {
	entries := field(registry, key)
	return if entries is map[string]json2.Any { entries } else { map[string]json2.Any{} }
}

pub fn valid_principal(user string) bool {
	return valid_digest(user)
}

pub fn valid_digest(value string) bool {
	return value.len == 71 && value.starts_with('sha256:') && value[7..].bytes().all(it.is_hex_digit())
		&& value == value.to_lower()
}
