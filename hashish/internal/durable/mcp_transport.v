module durable

import hashish.internal.contracts
import hashish.internal.model { encode, field, render, str_field }
import hashish.internal.schema
import hashish.internal.security { outcome_matches }
import json2
import rand

const mcp_versions = ['2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05']

pub fn mcp_version_supported(version string) bool {
	return version in mcp_versions
}

struct McpPeer {
	stage        int
	instructions string
}

struct McpListing {
mut:
	bytes   int
	count   int
	entries []McpTool
}

fn mcp_object(wire string) !map[string]json2.Any {
	if wire.len > 262144 { return error(mcp_unavailable) }
	value := doc_json(wire)!
	if value !is map[string]json2.Any { return error(mcp_unavailable) }
	return value
}

fn (mut c McpClient) admitted(index int, action int, raw string) bool {
	id := c.servers[index].id
	server := c.authorize(c.principal, id, '')
	tool := server && action == 4 && raw != '' && c.authorize(c.principal, id, raw)
	return contracts.mcp_exchange(c.peers[index].stage, action, c.current(), server, tool)
}

// A call has exactly one transport attempt. A response racing revocation,
// closure or a listing change cannot be used to resume or publish a result.
fn (mut c McpClient) exchange(index int, action int, params map[string]json2.Any) !(map[string]json2.Any, int) {
	return c.exchange_when(index, action, params, fn () bool { return true })!
}

fn (mut c McpClient) exchange_when(index int, action int, params map[string]json2.Any,
	script fn () bool) !(map[string]json2.Any, int) {
	method := match action {
		1 { 'initialize' }
		2 { 'notifications/initialized' }
		3 { 'tools/list' }
		4 { 'tools/call' }
		else { return error(mcp_unavailable) }
	}
	mut message := {
		'jsonrpc': json2.Any('2.0')
		'method':  method
	}
	id := rand.uuid_v4()
	if action != 2 {
		message['id'] = id
		message['params'] = params
	}
	name := str_field(params, 'name')
	request := encode(message)
	if !c.admitted(index, action, name) || (action == 4 && (!script() || !c.current())) { return error(mcp_unavailable) }
	server := c.servers[index]
	wire := server.exchange(request) or { return error(mcp_unavailable) }
	if !c.admitted(index, action, name) || (action == 4 && (!script() || !c.current())) { return error(mcp_unavailable) }
	if action == 2 {
		if wire != '' { return error(mcp_unavailable) }
		return map[string]json2.Any{}, 0
	}
	return mcp_response(wire, id)!, wire.len
}

// Managed transports also need this check before accepting negotiation
// fields. Reuse the catalog's strict parser and duplicate member check.
pub fn mcp_response(wire string, id string) !map[string]json2.Any {
	if id == '' { return error(mcp_unavailable) }
	response := mcp_object(wire)!
	if str_field(response, 'jsonrpc') != '2.0' || str_field(response, 'id') != id
		|| 'error' in response || 'method' in response || 'params' in response {
		return error(mcp_unavailable)
	}
	return query_object(response, 'result')!
}

fn (mut c McpClient) connect(index int) ! {
	if c.peers[index].stage in [2, 3] { return }
	result, _ := c.exchange(index, 1, {
		'protocolVersion': json2.Any(mcp_versions[0])
		'clientInfo':      {
			'name':    json2.Any('hashish-vroom')
			'version': model.version
		}
		'capabilities':    map[string]json2.Any{}
	})!
	info := query_object(result, 'serverInfo')!
	caps := query_object(result, 'capabilities')!
	tools := field(caps, 'tools')
	options := if tools is map[string]json2.Any { tools } else { map[string]json2.Any{} }
	stage := contracts.mcp_tool_stage('tools' in caps, tools is map[string]json2.Any,
		'listChanged' in options, field(options, 'listChanged') is bool)
	instructions := str_field(result, 'instructions')
	if !mcp_version_supported(str_field(result, 'protocolVersion')) || str_field(info, 'name') == ''
		|| str_field(info, 'version') == '' || stage == 0
		|| ('instructions' in result && field(result, 'instructions') !is string)
		|| instructions.len > 8192 || !outcome_matches('noCredentials', json2.null, instructions) {
		return error(mcp_unavailable)
	}
	c.peers[index] = McpPeer{ stage: 1 }
	c.exchange(index, 2, map[string]json2.Any{}) or {
		c.peers[index] = McpPeer{}
		return error(mcp_unavailable)
	}
	c.peers[index] = McpPeer{stage, instructions}
}

// A partial server list cannot silently transfer a plain name to another
// server. Duplicate raw names are refused even across separate pages.
fn (mut c McpClient) list(index int, part string, mut listing McpListing) ! {
	c.connect(index)!
	// Match Pi's followTools. A prompts-only or resources-only peer
	// completes initialization but never receives a tools/list request.
	if c.peers[index].stage == 3 { return }
	server := c.servers[index]
	ns := mcp_namespace(part, server.name, c.peers[index].instructions)
	mut names := map[string]bool{}
	mut cursors := map[string]bool{}
	mut params := map[string]json2.Any{}
	for page := 1; page <= 16; page++ {
		result, size := c.exchange(index, 3, params)!
		rows := field(result, 'tools')
		next := field(result, 'nextCursor')
		if rows !is []json2.Any || (next !is json2.Null && next !is string) {
			return error(mcp_unavailable)
		}
		cursor := str_field(result, 'nextCursor')
		listing.bytes += size
		state := contracts.mcp_page(page, listing.count, rows.len, listing.bytes, cursor != '', cursor in cursors)
		if state == 0 || cursor.len > 4096 { return error(mcp_unavailable) }
		listing.count += rows.len
		for row in rows.as_array() {
			if row !is map[string]json2.Any { return error(mcp_unavailable) }
			raw := str_field(row, 'name')
			if !text_ok(raw, 512, false) || raw in names { return error(mcp_unavailable) }
			names[raw] = true
			if !c.authorize(c.principal, server.id, raw) { continue }
			if ('title' in row && field(row, 'title') !is string)
				|| ('description' in row && field(row, 'description') !is string)
				|| ('outputSchema' in row && field(row, 'outputSchema') !is map[string]json2.Any) {
				return error(mcp_unavailable)
			}
			item := mcp_tool(index, server, part, ns, row)!
			if item.description.len > 65536 || !outcome_matches('noCredentials', json2.null,
				json2.Any([json2.Any(item.description), item.input, item.output])) {
				return error(mcp_unavailable)
			}
			listing.entries << item
		}
		if state == 1 { return }
		cursors[cursor] = true
		params['cursor'] = cursor
	}
	return error(mcp_unavailable)
}

fn mcp_schema(rule json2.Any) !schema.CatalogSchema {
	normal := doc_normal(rule)!
	if str_field(normal.as_map(), 'type') != 'object' { return error(mcp_unavailable) }
	return schema.catalog_schema(encode(normal))!
}

// Make sure both schemas can be enforced before any tool side effects.
fn mcp_arguments(item McpTool, wire string) !map[string]json2.Any {
	args := mcp_object(wire)!
	if !outcome_matches('noCredentials', json2.null, args) { return error(mcp_unavailable) }
	input := mcp_schema(item.input)!
	input.validate(args, 'arguments')!
	if item.output is map[string]json2.Any { mcp_schema(item.output)! }
	return args
}

fn (mut c McpClient) invoke(item McpTool, args map[string]json2.Any, script fn () bool) !json2.Any {
	result, _ := c.exchange_when(item.index, 4, {
		'name':      json2.Any(item.raw)
		'arguments': args
	}, script)!
	blocks := field(result, 'content')
	if blocks !is []json2.Any || ('isError' in result && field(result, 'isError') !is bool) {
		return error(mcp_unavailable)
	}
	failed := field(result, 'isError').bool()
	// Only the MCP result payload crosses the host boundary. Drop _meta
	// and unknown extensions, including per-block annotations.
	mut content := []json2.Any{}
	for block in blocks.as_array() {
		if block !is map[string]json2.Any || str_field(block, 'type') != 'text' || field(block, 'text') !is string {
			return error(mcp_unavailable)
		}
		content << json2.Any({
			'type': json2.Any('text')
			'text': str_field(block, 'text')
		})
	}
	mut whole := {
		'content': json2.Any(content)
	}
	if 'isError' in result { whole['isError'] = failed }
	if !failed && item.output is map[string]json2.Any {
		output := mcp_schema(item.output)!
		output.validate(query_object(result, 'structuredContent')!, 'structuredContent')!
	}
	mut visible := content.clone()
	if 'structuredContent' in result {
		value := query_object(result, 'structuredContent')!
		whole['structuredContent'] = value
		if visible.len == 0 {
			visible << json2.Any({
				'type': json2.Any('text')
				'text': render(value, .pretty)
			})
		}
	}
	if !outcome_matches('noCredentials', json2.null, whole) { return error(mcp_unavailable) }
	if failed && !visible.any(str_field(it.as_map(), 'text').trim_space() != '') {
		message := 'The MCP tool ' + c.servers[item.index].name + '/' + item.raw + ' failed.'
		visible << json2.Any({
			'type': json2.Any('text')
			'text': message
		})
	}
	return {
		'output':           json2.Any(visible)
		'isError':          failed
		'structuredOutput': whole
	}
}
