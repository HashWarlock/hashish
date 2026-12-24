module mcp

import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, str_field }
import hashish.internal.schema { schema_type }
import json2
import os

const mcp_versions = ['2025-11-25', '2025-06-18']

// The wire protocol can only list or call tools through an authenticated host.
// The host rechecks the principal and policy for every operation.
pub interface Tools {
	list_tools() !json2.Any
	invoke_tool(request map[string]json2.Any, ambiguous_consent bool) !json2.Any
}

pub struct Session {
pub mut:
	initialized bool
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

pub fn (mut session Session) respond(line string, endpoint Tools) ?string {
	request := parse_json(line) or { return rpc_error(json2.null, -32700, 'Parse error') }
	msg := if request is map[string]json2.Any { request.as_map() } else { map[string]json2.Any{} }
	id := field(msg, 'id')
	raw := msg['params'] or { json2.Any(map[string]json2.Any{}) }
	params := if raw is map[string]json2.Any { raw.as_map() } else { map[string]json2.Any{} }
	route, ready := contracts.mcp_route(session.initialized, str_field(msg, 'jsonrpc'),
		str_field(msg, 'method'), contracts.McpEnvelope{
			method_text:   field(msg, 'method') is string
			has_id:        'id' in msg
			id_text:       id is string
			id_integer:    schema_type(id, 'integer')
			params_object: raw is map[string]json2.Any
			protocol_text: field(params, 'protocolVersion') is string
		})
	session.initialized = ready
	match route {
		contracts.mcp_ignore { return none }
		-32602 {
			message := if raw is map[string]json2.Any {
				'Missing protocolVersion'
			} else {
				'Expected an object for params'
			}
			return rpc_error(id, route, message)
		}
		-32002 { return rpc_error(id, route, 'Initialize the server first') }
		-32601 { return rpc_error(id, route, 'Method not found') }
		contracts.mcp_ping { return rpc_result(id, map[string]json2.Any{}) }
		contracts.mcp_initialize {
			protocol := mcp_versions[contracts.mcp_protocol_index(str_field(params, 'protocolVersion'))]
			return rpc_result(id, {
				'protocolVersion': json2.Any(protocol)
				'capabilities':    json2.Any({
					'tools': json2.Any(map[string]json2.Any{})
				})
				'serverInfo':      json2.Any({
					'name':    json2.Any('hashish')
					'version': json2.Any(model.version)
				})
			})
		}
		contracts.mcp_list {
			tools := endpoint.list_tools() or { return rpc_error(id, -32001, err.msg()) }
			return rpc_result(id, tools)
		}
		contracts.mcp_call {
			// Preserve only the validation result. The authenticated host
			// resolves the alias before applying this to a generation.
			ambiguous := !model.valid_read_consent(line, request, field(params, 'arguments').as_map())
			return call_tool(endpoint, id, params, ambiguous)
		}
		else { return rpc_error(json2.null, -32600, 'Invalid request') }
	}
}

fn call_tool(endpoint Tools, id json2.Any, params map[string]json2.Any, ambiguous_consent bool) string {
	name := str_field(params, 'name')
	mut selection := {
		'args': params['arguments'] or { json2.Any(map[string]json2.Any{}) }
	}
	if name.starts_with('workflow.') {
		selection['workflow'] = name.all_after_first('.')
	} else {
		selection['skill'] = name
	}
	data := endpoint.invoke_tool(selection, ambiguous_consent) or { return mcp_content(id, err.msg(), true) }
	return mcp_content(id, encode(data), false)
}

pub fn (mut session Session) listen(endpoint Tools) ! {
	mut output := os.stdout()
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		if reply := session.respond(line, endpoint) {
			output.writeln(reply)!
			output.flush()
		}
	}
}
