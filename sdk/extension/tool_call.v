module extension

import encoding.utf8
import json2

// A model can propose one read per reply. Only the host authorizes and
// executes it. Keep provider diagnostics and private reasoning off the wire.
struct ToolCall {
	id            string
	name          string
	arguments     string
	model         string
	input_tokens  i64 @[json: 'inputTokens']
	output_tokens i64 @[json: 'outputTokens']
}

struct ProposedRead {
	Error
	call ToolCall
}

fn (_ ProposedRead) msg() string {
	return 'Model requested a read'
}

struct CallReply {
	protocol int = 1
	name     string
	call     ToolCall @[json: 'toolCall']
}

pub struct ReadTool {
pub:
	name        string               @[required]
	description string               @[required]
	schema      map[string]json2.Any @[json: 'inputSchema'; required]
}

pub struct ReadResult {
pub:
	id        string @[required]
	name      string @[required]
	arguments string @[required]
	output    string @[required]
}

// The host repeats the complete offer and ordered results for each request.
// A worker has no authority to retrieve or append results by itself.
pub struct ReadTurn {
pub:
	tools     []ReadTool
	results   []ReadResult
	limit     int
	discovery bool
}

// allows checks the current budget, declared alias, and prior call IDs.
pub fn (turn ReadTurn) allows(id string, name string) bool {
	return turn.results.len < turn.limit && turn.tools.any(it.name == name)
		&& !turn.results.any(it.id == id)
}

fn read_name(name string) bool {
	return name.len in 1 .. 65 && name[0] >= `a` && name[0] <= `z`
		&& name.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [`_`, `-`])
}

fn validate_call(id string, name string, arguments string) ! {
	if id.len !in 1 .. 129 || id.bytes().any(!it.is_alnum() && it !in [`_`, `-`])
		|| !read_name(name) || !valid_model_text(arguments) {
		return error('Invalid model tool call')
	}
	value := json2.decode[json2.Any](arguments, strict: true) or {
		return error('Invalid model tool arguments')
	}
	if value !is map[string]json2.Any { return error('Expected a tool arguments object') }
	check_model_members(arguments, false)!
}

fn read_offers(context map[string]json2.Any) ![]ReadTool {
	if context['toolMode']! != json2.Any('read') || context['modelTools']! !is []json2.Any
		|| 'allowToolSearch' in context || 'toolSearch' in context || 'saveToolMatches' in context
		|| 'includeSavedTools' in context || ('initialToolCount' in context && 'toolSearchDigest' !in context)
		|| json2.encode(context).len > 32768 {
		return error('Expected a bounded read context')
	}
	offers := context['modelTools']!.as_array()
	if offers.len !in 1 .. 33 { return error('Invalid read tool count') }
	mut tools := []ReadTool{cap: offers.len}
	mut seen := map[string]bool{}
	for offer in offers {
		if offer !is map[string]json2.Any || offer.as_map().len != 3
			|| offer.as_map()['inputSchema']! !is map[string]json2.Any {
			return error('Invalid read tool declaration')
		}
		tool := json2.decode_any[ReadTool](offer, strict: true)!
		if !read_name(tool.name) || tool.name in seen || !valid_model_text(tool.description)
			|| tool.schema['type']! != json2.Any('object') {
			return error('Invalid read tool declaration')
		}
		seen[tool.name] = true
		tools << tool
	}
	return tools
}

fn checked_result(value json2.Any, tools []ReadTool) !ReadResult {
	if value !is map[string]json2.Any || value.as_map().len != 4 {
		return error('Invalid tool result')
	}
	result := json2.decode_any[ReadResult](value, strict: true)!
	validate_call(result.id, result.name, result.arguments)!
	if !tools.any(it.name == result.name) || result.output.len > 16384
		|| result.output.trim_space() == '' || !utf8.validate_str(result.output)
		|| result.output.bytes().any(it == 127 || (it < 32 && it !in [`\n`, `\r`, `\t`])) {
		return error('Invalid tool result')
	}
	return result
}

// read_result accepts only the original single-read continuation.
pub fn read_result(context map[string]json2.Any, tools []ReadTool) !ReadResult {
	if 'toolCallLimit' in context || 'toolResults' in context || 'toolSearchDigest' in context
		|| 'initialToolCount' in context || 'includeSavedTools' in context {
		return error('Expected a single read result')
	}
	return checked_result(context['toolResult']!, tools)!
}

// read_tools validates the original single-read protocol. Workers must opt
// in to sequential reads by using read_turn and replaying its full history.
pub fn read_tools(context map[string]json2.Any) ![]ReadTool {
	if 'toolCallLimit' in context || 'toolResults' in context || 'toolSearchDigest' in context {
		return error('Expected a single read request')
	}
	return read_offers(context)!
}

// read_turn validates both wire formats. The first request omits results.
// A continuation must include a nonempty prefix of the approved history.
pub fn read_turn(context map[string]json2.Any) !ReadTurn {
	tools := read_offers(context)!
	mut results := []ReadResult{}
	if 'toolCallLimit' !in context {
		if 'toolResults' in context || 'toolSearchDigest' in context {
			return error('Unexpected read history')
		}
		if 'toolResult' in context { results << read_result(context, tools)! }
		return ReadTurn{tools, results, 1, false}
	}
	raw := context['toolCallLimit']!
	if 'toolResult' in context || json2.encode(raw) !in ['2', '3', '4'] {
		return error('Invalid sequential read limit')
	}
	limit := raw.int()
	if history := context['toolResults'] {
		if history !is []json2.Any || history.as_array().len !in 1 .. limit + 1 {
			return error('Invalid read history')
		}
		for value in history.as_array() {
			result := checked_result(value, tools)!
			if results.any(it.id == result.id) { return error('Duplicate read call ID') }
			results << result
		}
	}
	if 'toolSearchDigest' in context {
		check_discovery(context, tools, results)!
	}
	return ReadTurn{tools, results, limit, 'toolSearchDigest' in context}
}

// model_tool_call is a typed terminal response, handled only by respond.
// It carries no execution authority.
pub fn model_tool_call(id string, name string, arguments string, model string, input_tokens i64, output_tokens i64) IError {
	validate_call(id, name, arguments) or { return err }
	if !model_label(model) || input_tokens !in 0 .. 10000001 || output_tokens !in 0 .. 10000001 {
		return error('Invalid model tool call metadata')
	}
	return ProposedRead{ call: ToolCall{id, name, arguments, model, input_tokens, output_tokens} }
}

fn call_frame(name string, input map[string]json2.Any, call ToolCall) !string {
	if input['context']! !is map[string]json2.Any { return error('Missing model context') }
	context := input['context']!.as_map()
	turn := read_turn(context)!
	if !turn.allows(call.id, call.name)
		|| ('modelId' in input && input['modelId']! != json2.Any(call.model)) {
		return error('Unexpected model tool call')
	}
	if turn.discovery && call.name == 'tool_search' { search_limit(call.arguments)! }
	reply := json2.encode(CallReply{ name: name, call: call }, escape_unicode: true)
	if reply.len > max_bytes { return error('Extension reply too large') }
	return reply
}

// Tool argument progress never authorizes a read. The final response must
// still be model_tool_call with the same identity and combined raw text.
pub struct ToolDelta {
pub:
	id        string
	name      string
	sequence  int
	arguments string
}

struct ToolProgress {
	protocol int = 1
	name     string
	model    string
	part     ToolDelta @[json: 'toolDelta']
}

fn argument_frame(worker string, model string, delta ToolDelta) !string {
	if !model_name(worker) || !model_label(model) || !read_name(delta.name)
		|| delta.id.len !in 1 .. 129 || delta.id.bytes().any(!it.is_alnum() && it !in [`_`, `-`])
		|| delta.sequence !in 0 .. 300 || delta.arguments.len !in 1 .. 4097
		|| !utf8.validate_str(delta.arguments) {
		return error('Invalid tool progress')
	}
	frame := ToolProgress{name: worker, model: model, part: delta}
	return '\x1e' + json2.encode(frame) + '\n'
}

pub fn preview_tool(worker string, model string, delta ToolDelta) ! {
	write_preview(argument_frame(worker, model, delta)!)!
}
