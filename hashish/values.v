module hashish

import crypto.sha256
import json2
import strings

pub const version = '0.3.0'

struct Graph {
pub mut:
	nodes  []Node
	edges  []Edge
	digest string
}

struct Node {
pub mut:
	id     string
	kind   string
	title  string
	data   json2.Any
	source string
	hash   string
}

struct Edge {
pub mut:
	from     string
	relation string
	to       string
}

fn node_value(node Node) json2.Any {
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

fn edge_value(edge Edge) json2.Any {
	return {
		'from':     json2.Any(edge.from)
		'relation': json2.Any(edge.relation)
		'to':       json2.Any(edge.to)
	}
}

fn parse_json(text string) !json2.Any {
	return json2.decode[json2.Any](text, strict: true)!
}

fn field(obj map[string]json2.Any, key string) json2.Any {
	return obj[key] or { json2.Any(json2.null) }
}

fn str_field(obj map[string]json2.Any, key string) string {
	value := field(obj, key)
	return if value is string { value } else { '' }
}

fn strings_any(items []string) []json2.Any {
	return items.map(json2.Any(it))
}

fn sha(text string) string {
	return 'sha256:' + sha256.hexhash(text)
}

// JavaScript sorts UTF-16 code units. Supplementary characters sort between
// U+D7FF and U+E000. Other scalar values already sort correctly by UTF-8 bytes.
fn order_byte(c u8) int {
	return if c >= 0xee && c <= 0xef { int(c) + 8 } else { int(c) }
}

fn key_order(a &string, b &string) int {
	for i in 0 .. int_min(a.len, b.len) {
		if (*a)[i] != (*b)[i] {
			return order_byte((*a)[i]) - order_byte((*b)[i])
		}
	}
	return a.len - b.len
}

fn sorted_keys(keys []string) []string {
	mut result := keys.clone()
	result.sort_with_compare(key_order)
	return result
}

enum JsonStyle {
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

fn render(value json2.Any, style JsonStyle) string {
	mut out := strings.new_builder(256)
	write_json(mut out, value, style, 0)
	return out.str()
}

fn encode(value json2.Any) string {
	return render(value, .compact)
}

pub fn pretty(value json2.Any) string {
	return render(value, .pretty) + '\n'
}

fn digest(value json2.Any) string {
	return sha(render(value, .canonical))
}
