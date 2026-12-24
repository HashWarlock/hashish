module extension

import json2

const search_schema = '{"type":"object","properties":{"query":{"type":"string","minLength":1,"maxLength":500},"limit":{"type":"integer","minimum":1,"maximum":8}},"required":["query"],"additionalProperties":false}'

// The caller has already checked UTF-8, argument size and duplicate keys.
// read_turn validates history and call_frame checks the next proposal.
fn search_limit(arguments string) !int {
	args := json2.decode[map[string]json2.Any](arguments, strict: true)!
	if args['query']! !is string { return error('Expected a search query') }
	query := args['query']!.str()
	if !valid_model_text(query) || query.len > 500 || query.bytes().any(it < 32)
		|| query.contains('\u0085') || query.contains('\u2028') || query.contains('\u2029')
		|| args.keys().any(it !in ['query', 'limit']) {
		return error('Invalid catalog search query')
	}
	if 'limit' !in args { return 8 }
	// The sole numeric field must be an integer on the wire. json2.Any
	// can round a fractional token to a small integer.
	mut scanner := json2.new_scanner(arguments)
	for {
		token := scanner.next()!
		if token.kind == .eof { break }
		if token.kind == .float || (token.kind == .int && token.literal().len != 1) {
			return error('Expected an integer search limit')
		}
	}
	raw := json2.encode(args['limit']!)
	if raw.len != 1 || raw[0] < `1` || raw[0] > `8` { return error('Invalid catalog search limit') }
	return raw.int()
}

// The search declaration occupies the first of 32 slots. Only explicit
// positive integer counts can reserve the following slots for saved tools.
fn initial_tool_count(raw string) !int {
	if raw.len !in 1 .. 3 || !raw.bytes().all(it.is_digit()) || raw[0] == `0`
		|| raw.int() > 31 {
		return error('Invalid initial tool count')
	}
	return raw.int()
}

// A read can use an initially offered tool or one made available by an
// earlier search. The host verifies the exact ordered matches. Never
// interpret result prose as authorization.
fn check_discovery(context map[string]json2.Any, tools []ReadTool, results []ReadResult) ! {
	marker := context['toolSearchDigest']!
	if marker !is string { return error('Expected a catalog search digest') }
	hash := marker.str()
	if hash.len != 71 || !hash.starts_with('sha256:')
		|| !hash[7..].bytes().all(it.is_digit() || (it >= `a` && it <= `f`))
		|| tools[0].name != 'tool_search'
		|| tools[0].schema != json2.decode[map[string]json2.Any](search_schema, strict: true)! {
		return error('Invalid catalog search offer')
	}
	mut available := 1
	if raw := context['initialToolCount'] {
		available += initial_tool_count(json2.encode(raw))!
		if available > tools.len { return error('Missing initial catalog tools') }
	}
	for result in results {
		if result.name == 'tool_search' {
			available += search_limit(result.arguments)!
		} else if !tools[..int_min(available, tools.len)].any(it.name == result.name) {
			return error('Catalog tool used before discovery')
		}
	}
	if tools.len > available { return error('Unexpected catalog search declarations') }
}
