module durable

// Pi Roam plugins/mcp/{worker,code-mode-tools}.ts and packages/mcp/src/
// {naming,input-schema,result-schema}.ts. MIT, docs/vroom/PI-LICENSE.
import hashish.internal.contracts
import hashish.internal.model { field, sha, str_field }
import json2
import strings

fn mcp_part(label string) string {
	mut part := strings.new_builder(30)
	mut separator := false
	for b in label {
		if !b.is_alnum() {
			separator = true
			continue
		}
		if part.len > 0 && separator {
			if part.len >= 29 { break }
			part.write_u8(95)
		}
		separator = false
		part.write_u8(b)
		if part.len == 30 { break }
	}
	return if part.len == 0 { 'server' } else { part.str() }
}

// Reserve all plain names before deriving any suffix. The last held
// server gets the plain namespace, independent of reply or tool order.
fn mcp_parts(servers []McpServer) ![]string {
	mut owners := map[string]string{}
	mut plain := []string{}
	for server in servers {
		part := mcp_part(if server.alias == '' { server.name } else { server.alias })
		owners[part] = server.id
		plain << part
	}
	mut parts := []string{}
	for i, server in servers {
		part := plain[i]
		if owners[part] == server.id {
			parts << part
			continue
		}
		hash := sha(server.id)[7..]
		mut length := 6
		for length <= 64 && part + '_' + hash[..length] in owners { length += 2 }
		if length > 64 { return error(mcp_unavailable) }
		unique := part + '_' + hash[..length]
		owners[unique] = server.id
		parts << unique
	}
	return parts
}

fn mcp_name(part string, raw string, collision bool) string {
	mut name := strings.new_builder(96)
	name.write_string('mcp__' + part + '__')
	for ch in raw.runes() {
		if ch < 128 && u8(ch).is_alnum() {
			name.write_u8(u8(ch))
		} else {
			// JavaScript's non-Unicode regexp consumes UTF-16 code units.
			name.write_u8(95)
			if ch > 0xffff { name.write_u8(95) }
		}
	}
	plain := name.str()
	length := contracts.mcp_prefix(plain.len, collision)
	if !collision && length == plain.len { return plain }
	return plain[..length] + '_' + sha(part + '\x00' + raw)[7..15]
}

fn mcp_namespace(part string, name string, instructions string) json2.Any {
	lines := instructions.trim_space().split('\n')
	mut line := lines[0].trim_space()
	for item in lines {
		text := item.trim_space()
		if text != '' && !text.ends_with(':') {
			line = text
			break
		}
	}
	chars := line.runes()
	if chars.len > 250 { line = chars[..249].string().trim_space() + '…' }
	description := 'The MCP server "' + name + '"' + if line == '' { '.' } else { ': ' + line }
	mut ns := {
		'name':        json2.Any('mcp__' + part)
		'description': description
	}
	if instructions != '' { ns['instructions'] = instructions }
	return ns
}

// Rebase local references only in schemas, never in enum/default data
// or in a property name that happens to equal a schema keyword.
fn mcp_relocate(raw json2.Any, names bool) json2.Any {
	if raw is []json2.Any { return json2.Any(raw.map(mcp_relocate(it, false))) }
	if raw !is map[string]json2.Any { return raw }
	mut result := map[string]json2.Any{}
	for key, value in raw {
		if !names && key == r'$ref' && value is string && (value == '#' || value.starts_with('#/')) {
			result[key] = '#/properties/structuredContent' + value[1..]
		} else if !names && key in ['const', 'enum', 'default', 'examples'] {
			result[key] = value
		} else {
			map_of_rules := !names && value is map[string]json2.Any && key in [
				'properties',
				'patternProperties',
				'dependentSchemas',
				'dependencies',
				r'$defs',
				'definitions',
			]
			result[key] = mcp_relocate(value, map_of_rules)
		}
	}
	return result
}

fn mcp_result_schema(rule json2.Any) !json2.Any {
	mut shape := doc_json('{"type":"object","properties":{"content":{"type":"array","items":{"title":"McpContent","type":"object","properties":{"type":{"enum":["text","image","audio","resource_link","resource"]},"text":{"type":"string"},"data":{"type":"string"},"mimeType":{"type":"string"}},"required":["type"],"additionalProperties":true}},"structuredContent":{},"isError":{"type":"boolean"}},"required":["content"],"additionalProperties":true}')!.as_map().clone()
	if rule is map[string]json2.Any {
		mut props := field(shape, 'properties').as_map().clone()
		props['structuredContent'] = mcp_relocate(rule, false)
		shape['properties'] = props
	}
	return shape
}

struct McpTool {
	index       int
	server      string
	part        string
	raw         string
	description string
	input       json2.Any
	output      json2.Any
	namespace   json2.Any
}

fn mcp_tool(index int, server McpServer, part string, ns json2.Any, row map[string]json2.Any) !McpTool {
	raw := str_field(row, 'name')
	mut input := query_object(row, 'inputSchema')!.clone()
	if field(input, 'type') is json2.Null { input['type'] = 'object' }
	if 'properties' !in input { input['properties'] = map[string]json2.Any{} }
	mut description := str_field(row, 'description').trim_space()
	if description == '' { description = str_field(row, 'title').trim_space() }
	if description == '' { description = 'The MCP tool ' + raw + ' of ' + server.name + '.' }
	return McpTool{index, server.id, part, raw, description, json2.Any(input), field(row, 'outputSchema'), ns}
}

fn (tool McpTool) declaration(name string) !json2.Any {
	return {
		'name':                   json2.Any(name)
		'namespace':              tool.namespace
		'description':            tool.description
		'parameters':             tool.input
		'structuredOutputSchema': mcp_result_schema(tool.output)!
	}
}
