module toolsearch

import encoding.utf8
import hashish.internal.model { strings_any }
import json2

pub const default_limit = 8
pub const max_tools = 4096
pub const max_query_bytes = 4096
const max_query_terms = 256
const max_name_bytes = 512
const max_text_bytes = 64 * 1024
const max_catalog_bytes = 8 * 1024 * 1024

pub struct Tool {
pub:
	name        string
	description string
	parameters  json2.Any = json2.null
	deferred    bool
}

// The caller supplies only the current branch's authorized, deferred tools.
// A result is a proposal to update the next offer. It grants no permissions.
pub fn search(tools []Tool, query string, limit int) !json2.Any {
	if query.len > max_query_bytes || !utf8.validate_str(query) {
		return error('Invalid tool search query')
	}
	if trim_space(query) == '' { return error('query must not be empty') }
	if limit <= 0 { return error('limit must be a positive integer') }
	if tools.len > max_tools { return error('Tool catalog exceeds the search limit') }
	matches := rank(tools, query, limit)!
	mut names := []string{cap: matches.len}
	mut lines := []string{cap: matches.len}
	for index in matches {
		tool := tools[index]
		names << tool.name
		line := trim_space(tool.description).all_before('\n').trim_string_right('\r')
		lines << '- ${tool.name}: ${line}'
	}
	suffix := if names.len == 1 { '' } else { 's' }
	text := if names.len == 0 {
		'No matching tools found.'
	} else {
		'Loaded ${names.len} tool${suffix}. They are available from your next call:\n' + lines.join('\n')
	}
	loaded := json2.Any(strings_any(names))
	mut result := {
		'output':  json2.Any([json2.Any({
			'type': json2.Any('text')
			'text': text
		})])
		'details': json2.Any({
			'loaded': loaded
		})
	}
	if names.len > 0 {
		result['control'] = {
			'addTools': loaded
		}
	}
	return result
}
