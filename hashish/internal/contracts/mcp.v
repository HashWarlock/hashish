module contracts

pub const mcp_ignore = 0
pub const mcp_ping = 1
pub const mcp_initialize = 2
pub const mcp_list = 3
pub const mcp_call = 4

// The adapter distinguishes missing from explicit null IDs, and missing
// params (an empty object) from an invalid params value.
pub struct McpEnvelope {
pub:
	method_text   bool
	has_id        bool
	id_text       bool
	id_integer    bool
	params_object bool
	protocol_text bool
}

// Only a successful initialize can open the session. Even on an open
// session, notifications and malformed requests must never reach the host.
pub fn mcp_route(initialized bool, version string, method string, msg McpEnvelope) (route int, ready bool)
	ensures
		ready == (initialized || route == 2)
		(route == -32600) == (version != '2.0' || !msg.method_text
			|| (msg.has_id && !msg.id_text && !msg.id_integer))
		(route == 0) == (version == '2.0' && msg.method_text && !msg.has_id)
		(route > 0) == (version == '2.0' && msg.method_text && msg.has_id && (msg.id_text || msg.id_integer)
			&& msg.params_object && (method == 'ping' || (method == 'initialize' && msg.protocol_text)
			|| (initialized && (method == 'tools/list' || method == 'tools/call'))))
		route >= 0 || route == -32600 || route == -32602 || route == -32002 || route == -32601
		route != -32602 || !msg.params_object || (method == 'initialize' && !msg.protocol_text)
		route != -32002 || (!initialized && msg.params_object && method != 'initialize')
		route != -32601 || (initialized && msg.params_object && method != 'initialize')
		route <= 4
		route != 1 || method == 'ping'
		route != 2 || (method == 'initialize' && msg.protocol_text)
		route != 3 || (initialized && method == 'tools/list')
		route != 4 || (initialized && method == 'tools/call')
{
	mut decision := -32601
	if version != '2.0' || !msg.method_text {
		decision = -32600
	} else if !msg.has_id {
		decision = mcp_ignore
	} else if !msg.id_text && !msg.id_integer {
		decision = -32600
	} else if !msg.params_object {
		decision = -32602
	} else if method == 'ping' {
		decision = mcp_ping
	} else if method == 'initialize' {
		decision = if msg.protocol_text { mcp_initialize } else { -32602 }
	} else if !initialized {
		decision = -32002
	} else if method == 'tools/list' {
		decision = mcp_list
	} else if method == 'tools/call' {
		decision = mcp_call
	}
	return decision, initialized || decision == mcp_initialize
}

// Index zero selects the current protocol, including on version mismatch.
pub fn mcp_protocol_index(requested string) int
	ensures
		result >= 0 && result < 2
		(result == 1) == (requested == '2025-06-18')
{
	return if requested == '2025-06-18' { 1 } else { 0 }
}
