module testing

// Pi's ask_sign_in tool and request declaration (MIT, docs/vroom/PI-LICENSE).
// The worker gets a receipt and status, never a URL or credential.
import context
import hashish.internal.contracts
import hashish.internal.model { encode, str_field }
import json2
import time

pub const mcp_sign_in_type = 'pi.mcp.sign-in'

pub fn mcp_sign_in_form() RequestForm {
	return RequestForm{
		shape: .declared
		raised_by: 'agents'
		worker_raise: true
		input_schema: '{"type":"object","properties":{"server":{"type":"string"},"workspace":{"type":"string"}},"required":["server","workspace"],"additionalProperties":false}'
		answer_schema: request_empty_schema
		describe: fn (raw string) !string {
			return 'Sign in to MCP server ' + str_field(thing_args(raw)!, 'server')
		}
	}
}

pub struct McpSignInAsk {
pub:
	server       string
	why          string
	invocation   string
	conversation string
	tool_call    string
}

pub struct McpServerRead {
pub:
	workspace string
	status    string
	sourced   bool
	retrying  bool
}

// resolve is supplied by the hosted tool. It holds the server as this
// worker in its session or at its readable place and returns a live snapshot.
// Neither the model nor a serialized tool argument can choose a workspace.
pub fn (r HeldSessionRequests) ask_mcp_sign_in(ask McpSignInAsk,
	resolve fn (string, string, context.Context) !McpServerRead, ctx context.Context) !string {
	if !label(ask.server) || !request_text(ask.why, 1, 4000) || thing_cancelled(ctx)
		|| !r.host.instance.signed_worker(r.worker) {
		return error('invalid/requestArgs')
	}
	// As in Pi, wait only for a first connection. Reconnects with a
	// previous problem never extend the wait. No writer is held here.
	mut parent := ctx
	mut bounded, cancel := context.with_timeout(mut parent, 10 * time.second)
	defer { cancel() }
	done := bounded.done()
	mut found := resolve(r.worker.id, ask.server, bounded) or { return error('forbidden/notGiven') }
	for found.status == 'connecting' && !found.retrying && !found.sourced {
		select {
			_ := <-done { return error('invalid/requestArgs') }
			50 * time.millisecond {}
		}
		if !r.host.instance.signed_worker(r.worker) { return error('forbidden/notGiven') }
		found = resolve(r.worker.id, ask.server, bounded) or { return error('forbidden/notGiven') }
	}
	if thing_cancelled(bounded) { return error('invalid/requestArgs') }
	if !contracts.mcp_ask_sign_in(label(found.workspace), found.sourced, found.status == 'signIn',
		ask.why.runes().len) { return error('invalid/requestArgs') }
	payload := encode({
		'type': json2.Any(mcp_sign_in_type)
		'why': ask.why
		'input': json2.Any({'server': json2.Any(ask.server), 'workspace': found.workspace})
		'invocation': ask.invocation
		'origin': json2.Any({'conversation': json2.Any(ask.conversation), 'toolCall': ask.tool_call})
	})
	return r.dispatch('raise', payload, true, ctx)!
}

// Bind the visible request to both resource identifiers. Never accept
// an action for another card, including a card on the same server.
pub fn (r HeldRequest) may_sign_in(request string, server string, workspace string, ctx context.Context) !bool {
	if r.id != request { return false }
	row := thing_args(r.call('read', '{}', ctx)!)!
	input := (row['input'] or { return false }).as_map()
	return str_field(row, 'type') == mcp_sign_in_type && str_field(input, 'server') == server
		&& str_field(input, 'workspace') == workspace && row['canAnswer']! == json2.Any(true)
}

pub fn (r HeldRequest) reply_sign_in(request string, server string, workspace string, accept bool, ctx context.Context) ! {
	if !r.may_sign_in(request, server, workspace, ctx)! { return error('forbidden/notGiven') }
	if accept {
		r.call('answer', '{"answer":{}}', ctx)!
	} else {
		r.call('decline', '{}', ctx)!
	}
}
