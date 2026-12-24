module engine

import hashish.internal.mcp
import json2

struct McpSession {
	root string
	host Host @[required]
mut:
	protocol mcp.Session
}

// Bind the authenticated principal once. Each operation rechecks the session,
// the approved registry and the user's agent grants through Host.call.
fn new_mcp_session(root string, host Host) !McpSession {
	user := host.call(root, Operation{ action: 'mcp.connect' })!
	return McpSession{ root: root, host: Host{ ...host, user: user.str() } }
}

fn (session McpSession) list_tools() !json2.Any {
	return session.host.call(session.root, Operation{ action: 'mcp.list' })
}

fn (session McpSession) invoke_tool(request map[string]json2.Any, ambiguous_consent bool) !json2.Any {
	return session.host.call(session.root, Operation{
		action:            'mcp.call'
		request:           request
		ambiguous_consent: ambiguous_consent
	})
}

// serve_harness handles newline-delimited JSON-RPC and only exposes brokered tools.
pub fn serve_harness(root string, policy string) ! {
	mut session := new_mcp_session(root, harness_host(policy))!
	session.protocol.listen(session)!
}
