module roomdebug

// Pi plugins/debug/steps.ts. Count visible text in UTF-16 units and
// serialized arguments in UTF-8 bytes. Never copy private thinking text
// or the original image payload into an entry summary.
import hashish.internal.durable
import hashish.internal.model { encode, field, str_field, strings_any }
import json2
import strings
import unicode

fn list(row map[string]json2.Any, key string) ![]json2.Any {
	value := row[key] or { return []json2.Any{} }
	if value !is []json2.Any { return error(unavailable) }
	return value
}

fn obj(row map[string]json2.Any, key string) !map[string]json2.Any {
	value := row[key] or { return map[string]json2.Any{} }
	if value !is map[string]json2.Any { return error(unavailable) }
	return value
}

fn units(text string) int {
	mut total := 0
	for c in text.runes() { total += if c > 0xffff { 2 } else { 1 } }
	return total
}

// Truncate at a complete code point even if the limit falls halfway
// through a surrogate pair.
fn cut(text string, max int) string {
	if text.len <= max { return text }
	mut used := 0
	mut last := 0
	for c in text.runes() {
		used += if c > 0xffff { 2 } else { 1 }
		if used > max { return text[..last] + '…' }
		if used < max { last += c.length_in_bytes() }
	}
	return text
}

fn preview(text string) string {
	mut out := strings.new_builder(164)
	mut pending := false
	for c in text.runes() {
		if c == 0xfeff || (c != 0x85 && unicode.is_space(c)) {
			pending = out.len > 0
			continue
		}
		if pending {
			out.write_u8(32)
			pending = false
		}
		out.write_rune(c)
		if out.len > 648 { break }
	}
	return cut(out.str(), 160)
}

struct Content {
	text     string
	images   int
	thinking int
	args     int
	calls    []json2.Any
}

fn content_of(m map[string]json2.Any) !Content {
	value := field(m, 'content')
	role := str_field(m, 'role')
	if value is string && role in ['system', 'user'] { return Content{ text: value } }
	if value !is []json2.Any { return error(unavailable) }
	mut text := strings.new_builder(256)
	mut images := 0
	mut thinking := 0
	mut args := 0
	mut calls := []json2.Any{}
	for part in value {
		if part !is map[string]json2.Any { return error(unavailable) }
		match str_field(part, 'type') {
			'text' { text.write_string(str_field(part, 'text')) }
			'image' { images++ }
			'thinking' { thinking += units(str_field(part, 'thinking')) }
			'toolCall' {
				if role != 'assistant' || 'arguments' !in part { return error(unavailable) }
				raw := encode(field(part, 'arguments'))
				args += units(raw)
				calls << json2.Any({
					'id':    field(part, 'id')
					'name':  field(part, 'name')
					'bytes': raw.len
				})
			}
			else { return error(unavailable) }
		}
	}
	return Content{text.str(), images, thinking, args, calls}
}

fn names(rows []json2.Any, key string) []json2.Any {
	mut result := []json2.Any{}
	for row in rows {
		if row is string {
			result << row
		} else {
			result << field(row.as_map(), key)
		}
	}
	return result
}

fn nested_calls(m map[string]json2.Any) !([]json2.Any, bool) {
	recorded := 'nestedCalls' in m
	if !recorded && str_field(m, 'toolName') != 'codemode' { return []json2.Any{}, true }
	group := obj(m, if recorded { 'nestedCalls' } else { 'details' })!
	mut result := []json2.Any{}
	for item in list(group, 'calls')! {
		if item !is map[string]json2.Any { return error(unavailable) }
		status := str_field(item, 'status')
		mut args_text := field(item, 'args')
		if recorded {
			args_text = if 'arguments' in item {
				json2.Any(cut(encode(field(item, 'arguments')), 200))
			} else {
				json2.Any(json2.null)
			}
		}
		result << json2.Any({
			'name':       field(item, 'name')
			'args':       args_text
			'status':     if status in ['ok', 'error'] { status } else { 'unfinished' }
			'durationMs': field(item, 'durationMs')
			'error':      field(item, 'error')
		})
	}
	return result, !recorded || 'complete' !in group || field(group, 'complete').bool()
}

fn step_message(m map[string]json2.Any) !json2.Any {
	role := str_field(m, 'role')
	at := integer(field(m, 'timestamp'))!
	c := content_of(m)!
	mut row := {
		'role': json2.Any(role)
		'at':   json2.Any(at)
	}
	if role != 'system' { row['preview'] = preview(c.text) }
	if role in ['user', 'toolResult'] {
		row['chars'] = units(c.text)
		row['images'] = c.images
	}
	if role in ['assistant', 'toolResult'] {
		row['durationMs'] = field(m, 'durationMs')
		span_time(at, m, role == 'toolResult')!
	}
	match role {
		'user' {}
		'assistant' {
			for key in ['provider', 'model', 'responseModel', 'api', 'thinkingLevel', 'stopReason',
				'errorMessage'] {
				row[key] = field(m, key)
			}
			usage := obj(m, 'usage')!
			u := durable.pi_usage(usage) or { return error(unavailable) }
			row['usage'] = {
				'input':      json2.Any(u.input)
				'output':     u.output
				'cacheRead':  u.cache_read
				'cacheWrite': u.cache_write
				'reasoning':  field(usage, 'reasoning')
				'cost':       u.cost.total
			}
			row['textChars'] = units(c.text)
			row['thinkingChars'] = c.thinking
			row['calls'] = c.calls
		}
		'toolResult' {
			nested, complete := nested_calls(m)!
			row['nested'] = nested
			row['nestedComplete'] = complete
			row['call'] = field(m, 'toolCallId')
			row['tool'] = field(m, 'toolName')
			row['isError'] = field(m, 'isError')
		}
		'system' {
			mut set := []string{}
			mut removed := []string{}
			for key, v in obj(m, 'sections')! {
				if v is json2.Null { removed << key } else { set << key }
			}
			row['sections'] = strings_any(set)
			row['removed'] = strings_any(removed)
			row['toolsAdded'] = names(list(m, 'toolsAdded')!, 'name')
			row['toolsRemoved'] = names(list(m, 'toolsRemoved')!, 'name')
			row['contentChars'] = units(c.text)
		}
		else { return error(unavailable) }
	}
	return row
}

fn step_of(entry json2.Any) !json2.Any {
	if entry !is map[string]json2.Any { return error(unavailable) }
	id := integer(field(entry, 'id'))!
	if id < 1 || str_field(entry, 'kind') == '' { return error(unavailable) }
	mut messages := []json2.Any{}
	for m in list(entry, 'model')! {
		if m !is map[string]json2.Any { return error(unavailable) }
		messages << step_message(m)!
	}
	return {
		'entry':     json2.Any(id)
		'kind':      field(entry, 'kind')
		'task':      field(entry, 'byTaskId')
		'head':      field(entry, 'head')
		'dataBytes': if 'data' in entry { encode(field(entry, 'data')).len } else { 0 }
		'messages':  messages
	}
}
