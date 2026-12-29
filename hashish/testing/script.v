module testing

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

const call_prefix = '\x01call '
const calls_prefix = '\x01calls '

pub struct Call {
pub:
	tool string
	args json2.Any = json2.null
}

pub struct Result {
pub:
	tool     string
	is_error bool
	text     string
}

fn (call Call) valid() bool {
	return label(call.tool) && call.args is map[string]json2.Any && model.encode(call.args).len <= 2048
}

pub fn call_answer(tool string, args json2.Any) !string {
	call := Call{tool, args}
	if !call.valid() { return error(unavailable) }
	return call_prefix + tool + ' ' + model.encode(args)
}

pub fn calls_answer(calls []Call) !string {
	if !contracts.fixture_calls(false, true, calls.len, calls.all(it.valid())) {
		return error(unavailable)
	}
	mut items := []json2.Any{}
	for call in calls {
		items << json2.Any({
			'tool': json2.Any(call.tool)
			'args': call.args
		})
	}
	return calls_prefix + model.encode(items)
}

fn decode_calls(text string) ![]Call {
	single := text.starts_with(call_prefix)
	many := text.starts_with(calls_prefix)
	mut calls := []Call{}
	if single {
		rest := text[call_prefix.len..]
		space := rest.index(' ') or { return error(unavailable) }
		calls << Call{rest[..space], model.parse_json(rest[space + 1..]) or { return error(unavailable) }}
	} else if many {
		raw := model.parse_json(text[calls_prefix.len..]) or { return error(unavailable) }
		if raw !is []json2.Any || raw.as_array().len > 8 { return error(unavailable) }
		for value in raw.as_array() {
			if value !is map[string]json2.Any { return error(unavailable) }
			row := value.as_map()
			if row.len != 2 { return error(unavailable) }
			calls << Call{str_field(row, 'tool'), field(row, 'args')}
		}
	}
	if !contracts.fixture_calls(single, many, calls.len, calls.all(it.valid())) {
		return error(unavailable)
	}
	return calls
}

// Test provider mode chooses by assistant history and repeats the last
// response. A driven conversation below consumes the queue once instead.
pub fn scripted(script []string, messages []json2.Any) !string {
	if script.len == 0 { return 'ok' }
	seen := messages.filter(str_field(it.as_map(), 'role') == 'assistant').len
	index := contracts.fixture_answer(seen, script.len, true)
	if index < 0 { return error(unavailable) }
	return script[index]
}

pub fn tool_results(messages []json2.Any) []Result {
	mut rows := []Result{}
	for message in messages {
		obj := message.as_map()
		if str_field(obj, 'role') != 'toolResult' { continue }
		mut text := []string{}
		for block in field(obj, 'content').as_array() {
			if str_field(block.as_map(), 'type') == 'text' {
				text << str_field(block.as_map(), 'text')
			}
		}
		rows << Result{str_field(obj, 'toolName'), field(obj, 'isError') == json2.Any(true), text.join('')}
	}
	return rows
}

pub fn prompt_sections(messages []json2.Any) map[string]string {
	mut result := map[string]string{}
	for message in messages {
		obj := message.as_map()
		if str_field(obj, 'role') != 'system' { continue }
		for key, value in field(obj, 'sections').as_map() {
			if value is string {
				result[key] = value
			} else if value is json2.Null {
				result.delete(key)
			}
		}
	}
	return result
}

@[heap]
struct Script {
mut:
	prompt    string
	queue     []string
	cursor    int
	last      []json2.Any
	tools     []string
	generated bool
}

// A worker's serial gate owns the model and the submission together.
// Stable IDs let a replay-safe test tool identify retries.
fn (mut script Script) answer(request json2.Any) !json2.Any {
	req := request.as_map()
	mut messages := []json2.Any{}
	if script.prompt != '' { messages << model.parse_json(script.prompt)! }
	messages << field(req, 'messages').as_array()
	script.last = messages.clone()
	script.tools = field(req, 'tools').as_array().map(it.str())
	index := contracts.fixture_answer(script.cursor, script.queue.len, false)
	if index < 0 { return error('The scripted model needs another answer') }
	script.generated = true
	text := script.queue[index]
	if !text.starts_with(call_prefix) && !text.starts_with(calls_prefix) {
		return {
			'answer': json2.Any(text)
		}
	}
	mut items := []json2.Any{}
	for i, call in decode_calls(text)! {
		id := 'test-' + field(req, 'runId').str() + '-' + messages.len.str() + '-' + i.str()
		items << json2.Any({
			'id':        json2.Any(id)
			'name':      call.tool
			'arguments': call.args
		})
	}
	return {
		'calls': json2.Any(items)
	}
}

fn (mut script Script) advance(committed bool) ! {
	next := contracts.fixture_consume(script.cursor, script.queue.len, script.generated, committed)
	script.generated = false
	if next < 0 { return error(unavailable) }
	script.cursor = next
}

// A synthetic classifier, matching the fixture's fixed answers.
pub fn classify(kind string, choices []string) !json2.Any {
	match kind {
		'choice' {
			choice := if choices.len > 0 { choices[0] } else { '' }
			return {
				'type':          json2.Any('choice')
				'choice':        choice
				'probabilities': {
					choice: json2.Any(1)
				}
				'confidence':    1
			}
		}
		'score' {
			return {
				'type':       json2.Any('score')
				'score':      0
				'confidence': 1
			}
		}
		'bool' {
			return {
				'type':        json2.Any('bool')
				'probability': 1
			}
		}
		else { return error(unavailable) }
	}
}

pub struct Hold {
pub:
	slot  string
	kind  string
	thing string
	id    string
}

// Entries are in the same order as the worker's holding. A concrete
// kind's slot takes precedence over an interface-wide fallback.
pub fn held(entries []Hold, thing string) ?Hold {
	return entries[held_index(entries, thing)?]
}

fn held_index[T](entries []T, thing string) ?int {
	mut fallback := -1
	for i, entry in entries {
		if entry.thing != thing { continue }
		if entry.kind == entry.slot { return i }
		if fallback == -1 { fallback = i }
	}
	if fallback < 0 { return none }
	return fallback
}
