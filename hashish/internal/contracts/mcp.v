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

// A negative arity rejects the command. Options accumulate by scope:
// product root, reviewed policy, then activity filters.
pub fn cli_command(command string) (arity int, scope int)
	ensures
		arity >= -1 && arity <= 2
		(arity == 1) == (command == 'run')
		(arity == 2) == (command == 'rules')
		(arity == -1) == (scope == 0)
		scope >= 0 && scope <= 3
		(scope == 1) == (command == 'login' || command == 'logout' || command == 'whoami'
			|| command == 'pin' || command == 'sync' || command == 'check')
		(scope == 2) == (command == 'review' || command == 'rules' || command == 'run'
			|| command == 'skills' || command == 'harness-mcp')
		(scope == 3) == (command == 'activity')
{
	mut count := 0
	mut options := 0
	if command == 'login' || command == 'logout' || command == 'whoami' || command == 'pin'
		|| command == 'sync' || command == 'check' {
		options = 1
	} else if command == 'run' {
		count = 1
		options = 2
	} else if command == 'rules' {
		count = 2
		options = 2
	} else if command == 'review' || command == 'skills' || command == 'harness-mcp' {
		options = 2
	} else if command == 'activity' {
		options = 3
	} else {
		count = -1
	}
	return count, options
}

// No command can take identity or approval from an option.
pub fn cli_option(scope int, key string, long_option bool, duplicate bool) bool
	ensures
		result == (long_option && !duplicate && scope >= 1 && scope <= 3
			&& (key == 'root' || (scope >= 2 && key == 'policy')
				|| (scope == 3 && (key == 'trace' || key == 'user' || key == 'limit'))))
{
	if !long_option || duplicate || scope < 1 || scope > 3 {
		return false
	}
	if key == 'root' {
		return true
	}
	if key == 'policy' {
		return scope >= 2
	}
	return scope == 3 && (key == 'trace' || key == 'user' || key == 'limit')
}

// Zero means a rejected conversion. The audit report applies its own cap.
pub fn cli_number(value i64) int
	ensures
		result >= 0 && result <= 2147483647
		(result == 0) == (value < 1 || value > 2147483647)
		result == 0 || result == value
{
	if value <= 0 || value > 2147483647 {
		return 0
	}
	return int(value)
}
