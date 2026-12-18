module hashish

import json2
import os

const mcp_versions = ['2025-11-25', '2025-06-18']

struct McpSession {
	root string
	host Host @[required]
mut:
	initialized bool
}

// Bind the authenticated principal once. Each operation rechecks the session,
// the approved registry and the user's agent grants through Host.call.
fn new_mcp_session(root string, host Host) !McpSession {
	user := host.call(root, Operation{ action: 'mcp.connect' })!
	return McpSession{ root: root, host: Host{ ...host, user: user.str() } }
}

fn rpc_error(id json2.Any, code int, message string) string {
	return encode({
		'jsonrpc': json2.Any('2.0')
		'id':      id
		'error':   json2.Any({
			'code':    json2.Any(code)
			'message': json2.Any(message)
		})
	})
}

fn rpc_result(id json2.Any, result json2.Any) string {
	return encode({
		'jsonrpc': json2.Any('2.0')
		'id':      id
		'result':  result
	})
}

fn mcp_content(id json2.Any, text string, failed bool) string {
	content := json2.Any({
		'type': json2.Any('text')
		'text': json2.Any(text)
	})
	mut result := {
		'content': json2.Any([content])
	}
	if failed {
		result['isError'] = true
	}
	return rpc_result(id, result)
}

fn (mut session McpSession) respond(line string) ?string {
	request := parse_json(line) or { return rpc_error(json2.null, -32700, 'Parse error') }
	msg := request.as_map()
	method := field(msg, 'method')
	if str_field(msg, 'jsonrpc') != '2.0' || method !is string {
		return rpc_error(json2.null, -32600, 'Invalid request')
	}
	id := msg['id'] or { return none } // Notifications receive no reply.
	if id !is string && !schema_type(id, 'integer') {
		return rpc_error(json2.null, -32600, 'Invalid request')
	}
	params := msg['params'] or { json2.Any(map[string]json2.Any{}) }
	if params !is map[string]json2.Any {
		return rpc_error(id, -32602, 'Expected an object for params')
	}
	if method == 'ping' {
		return rpc_result(id, map[string]json2.Any{})
	}
	if method == 'initialize' {
		requested := field(params, 'protocolVersion')
		if requested !is string {
			return rpc_error(id, -32602, 'Missing protocolVersion')
		}
		protocol := if requested in mcp_versions { requested } else { mcp_versions[0] }
		session.initialized = true
		return rpc_result(id, {
			'protocolVersion': json2.Any(protocol)
			'capabilities':    json2.Any({
				'tools': json2.Any(map[string]json2.Any{})
			})
			'serverInfo':      json2.Any({
				'name':    json2.Any('hashish')
				'version': json2.Any(version)
			})
		})
	}
	if !session.initialized {
		return rpc_error(id, -32002, 'Initialize the server first')
	}
	if method !in ['tools/list', 'tools/call'] {
		return rpc_error(id, -32601, 'Method not found')
	}
	if method == 'tools/list' {
		tools := session.host.call(session.root, Operation{ action: 'mcp.list' }) or { return rpc_error(id, -32001, err.msg()) }
		return rpc_result(id, tools)
	}
	name := str_field(params, 'name')
	mut selection := {
		'args': params['arguments'] or { json2.Any(map[string]json2.Any{}) }
	}
	if name.starts_with('workflow.') {
		selection['workflow'] = name.all_after_first('.')
	} else {
		selection['skill'] = name
	}
	data := session.host.call(session.root, Operation{ action: 'mcp.call', request: selection }) or { return mcp_content(id, err.msg(), true) }
	return mcp_content(id, encode(data), false)
}

// serve_harness handles newline-delimited JSON-RPC and only exposes brokered tools.
pub fn serve_harness(root string, policy string) ! {
	mut session := new_mcp_session(root, harness_host(policy))!
	session.listen()!
}

fn (mut session McpSession) listen() ! {
	mut output := os.stdout()
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		if reply := session.respond(line) {
			output.writeln(reply)!
			output.flush()
		}
	}
}
