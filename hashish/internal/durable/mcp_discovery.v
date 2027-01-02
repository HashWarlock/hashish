module durable

// Compact TypeScript discovery for MCP script sessions. See Pi's
// packages/codemode/src/discovery.ts, docs/vroom/PI-LICENSE.
import hashish.internal.model { encode, field, str_field }
import json2

const mcp_content_type = 'type McpContent = { type: "text" | "image" | "audio" | "resource_link" | "resource"; text?: string; data?: string; mimeType?: string };'

// Untrusted schema text must not create another declaration. The validated
// wire schema, never this description, controls argument admission.
fn mcp_script_type(raw json2.Any, depth int) string {
	if depth > 5 || raw !is map[string]json2.Any { return 'unknown' }
	if raw.as_map().keys().any(it in [r'$ref', 'allOf', 'anyOf', 'oneOf', 'not']) {
		return 'unknown'
	}
	kind := str_field(raw, 'type')
	match kind {
		'integer', 'number' { return 'number' }
		'string', 'boolean', 'null' { return kind }
		'array' { return mcp_script_type(field(raw, 'items'), depth + 1) + '[]' }
		'object' {
			properties := field(raw, 'properties')
			if properties !is map[string]json2.Any { return 'object' }
			if properties.len == 0 { return '{}' }
			if properties.len > 32 { return 'object' }
			required := field(raw, 'required')
			mut members := []string{}
			for key, shape in properties {
				if key.len == 0 || key.len > 128 { return 'object' }
				label := if !key[0].is_digit() && key.bytes().all(code_word(it)) {
					key
				} else {
					encode(json2.Any(key)).replace('\u2028', r'\u2028').replace('\u2029', r'\u2029')
				}
				needed := required is []json2.Any && required.as_array().any(it.str() == key)
				member := label + if needed { ': ' } else { '?: ' }
				members << member + mcp_script_type(shape, depth + 1)
			}
			return '{ ' + members.join('; ') + ' }'
		}
		else { return 'unknown' }
	}
}

fn mcp_comment(text string) string {
	// Keep the entire comment on one physical line.
	return text.fields().join(' ').replace('\u2028', ' ').replace('\u2029', ' ')
}

fn (s McpScript) describe(namespace string) !string {
	mut lines := ['// ' + namespace]
	mut names := []string{}
	for name in s.names {
		item := s.index.tools[name]
		if namespace != 'mcp__' + item.part { continue }
		if names.len == 0 {
			instructions := mcp_comment(str_field(item.namespace.as_map(), 'instructions'))
			if instructions != '' && instructions.len <= 512 { lines << '// ' + instructions }
		}
		names << name
		for line in item.description.split('\n') {
			comment := mcp_comment(line)
			if comment != '' { lines << '// ' + comment }
		}
		input := mcp_script_type(item.input, 0)
		structured := mcp_script_type(item.output, 0)
		lines << 'tools.' + name + '(args: ' + input + '): Promise<{ content: McpContent[]; structuredContent?: ' +
			structured + '; isError?: boolean }>;'
	}
	if names.len == 0 { return error(mcp_unavailable) }
	text := mcp_content_type + '\n\n' + lines.join('\n')
	// Leave room for the return object in the durable script journal.
	if encode(json2.Any(text)).len <= 1900 { return text }
	return '// ' + namespace + '\n' + names.map('tools.' + it).join(', ')
}
