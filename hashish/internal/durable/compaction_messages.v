module durable

// Pi packages/ai/src/utils/{estimate,text}.ts and Durable compaction.ts.
// Model messages are already-authorized JSON. Retain the original records
// for ordered history while separately projecting visible summary text.
import encoding.utf8
import hashish.internal.model { encode, field, str_field }
import hashish.internal.schema { schema_integer }
import json2
import math
import time

const compaction_budget = 8 * 1024 * 1024
const compaction_limit = 65536

struct CompactionCall {
	id      string
	name    string
	display string
}

struct CompactionMessage {
	raw       json2.Any
	role      string
	text      []string
	calls     []CompactionCall
	result_id string
	tokens    i64
	usage     i64
	entry_id  i64
}

// Bound depth and aggregate work before recursively encoding tool data.
struct CompactionBudget {
mut:
	left  int = compaction_budget
	nodes int = compaction_limit * 8
}

fn compaction_string(text string, remaining int) !int {
	if text.len > remaining || !utf8.validate_str(text) { return error('Invalid compaction text') }
	return remaining - text.len
}

fn (mut budget CompactionBudget) compaction_accept(value json2.Any, depth int) ! {
	if depth > 32 || budget.nodes == 0 { return error('Compaction message limit exceeded') }
	budget.nodes--
	match value {
		string { budget.left = compaction_string(value, budget.left)! }
		map[string]json2.Any {
			for k, v in value {
				budget.left = compaction_string(k, budget.left)!
				budget.compaction_accept(v, depth + 1)!
			}
		}
		[]json2.Any {
			for v in value { budget.compaction_accept(v, depth + 1)! }
		}
		time.Time { return error('Expected JSON compaction data') }
		f32, f64 {
			n := value.f64()
			if math.is_nan(n) || math.is_inf(n, 0) { return error('Invalid compaction number') }
		}
		bool, json2.Null {}
		else {
			n, problem := schema_integer(value)
			if problem != 0 || n < -compaction_safe || n > compaction_safe {
				return error('Invalid compaction integer')
			}
		}
	}
}

fn compaction_units(text string) int {
	mut count := 0
	for b in text {
		if b < 0x80 || b >= 0xc0 { count++ }
		if b >= 0xf0 { count++ }
	}
	return count
}

fn compaction_estimate(chars i64) i64 {
	return (chars * 2 + 6) / 7
}

fn compaction_count(obj map[string]json2.Any, key string) !i64 {
	if key !in obj { return 0 }
	n, problem := schema_integer(field(obj, key))
	if problem != 0 || n < 0 || n > compaction_safe { return error('Invalid compaction usage') }
	return n
}

fn compaction_usage(message map[string]json2.Any) !i64 {
	if 'usage' !in message { return 0 }
	value := field(message, 'usage')
	if value !is map[string]json2.Any { return error('Invalid compaction usage') }
	total := compaction_count(value, 'totalTokens')!
	if total > 0 { return total }
	mut sum := i64(0)
	for key in ['input', 'output', 'cacheRead', 'cacheWrite'] {
		sum += compaction_count(value, key)!
	}
	if sum > compaction_safe { return error('Invalid compaction usage') }
	return sum
}

fn compaction_system(message map[string]json2.Any, text []string) !i64 {
	mut sections := [text.join('\n')]
	if 'sections' in message {
		data := field(message, 'sections')
		if data !is map[string]json2.Any { return error('Invalid compaction sections') }
		for _, section in data {
			if section is json2.Null { continue }
			if section !is string { return error('Invalid compaction section') }
			sections << section
		}
	}
	mut tokens := compaction_estimate(compaction_units(sections.filter(it != '').join('\n\n')))
	for key in ['toolsAdded', 'toolsRemoved'] {
		if key !in message { continue }
		tools := field(message, key)
		if tools !is []json2.Any { return error('Invalid compaction tool list') }
		if tools.len > 0 { tokens += compaction_estimate(compaction_units(encode(tools))) }
	}
	return tokens
}

fn compaction_message(raw json2.Any, entry_id i64) !CompactionMessage {
	return measured_message(raw, entry_id, false)!
}

// A committed reader feed can replace a mention expansion with its
// size. Only that projection can count the placeholder as held content.
fn measured_message(raw json2.Any, entry_id i64, feed bool) !CompactionMessage {
	original := raw
	if raw !is map[string]json2.Any { return error('Expected a compaction message') }
	role := str_field(raw, 'role')
	if role !in ['user', 'system', 'assistant', 'toolResult'] {
		return error('Unexpected compaction role')
	}
	result_id := str_field(raw, 'toolCallId')
	if role == 'toolResult' && result_id == '' { return error('Missing tool call ID') }
	mut text := []string{}
	mut calls := []CompactionCall{}
	mut chars := i64(0)
	content := field(raw, 'content')
	if content is string && role in ['user', 'system'] {
		text << content
		chars = compaction_units(content)
	} else if content is []json2.Any {
		for block in content {
			if block !is map[string]json2.Any { return error('Expected a compaction block') }
			kind := str_field(block, 'type')
			if kind == 'text' {
				value := field(block, 'text')
				if value !is string { return error('Invalid compaction text block') }
				text << value
				if feed && role in ['user', 'toolResult'] {
					chars = figure_add(chars, feed_chars(block, compaction_units(value)))!
				} else {
					chars += compaction_units(value)
				}
			} else if kind == 'image' && role in ['user', 'toolResult'] {
				chars = if feed { figure_add(chars, 4800)! } else { chars + 4800 }
			} else if kind == 'thinking' && role == 'assistant' {
				thought := field(block, 'thinking')
				if thought !is string { return error('Invalid compaction thinking block') }
				chars += compaction_units(thought)
			} else if kind == 'toolCall' && role == 'assistant' {
				id := str_field(block, 'id')
				name := str_field(block, 'name')
				args := field(block, 'arguments')
				if id == '' || name == '' || args !is map[string]json2.Any {
					return error('Invalid compaction tool call')
				}
				chars += compaction_units(name) + compaction_units(encode(args))
				mut pairs := []string{}
				for k, v in args.as_map() {
					pairs << k + '=' + encode(v)
				}
				calls << CompactionCall{id, name, name + '(' + pairs.join(', ') + ')'}
			} else {
				return error('Unexpected compaction block')
			}
		}
	} else {
		return error('Invalid compaction message content')
	}
	return CompactionMessage{
		raw:       original
		role:      role
		text:      text
		calls:     calls
		result_id: result_id
		tokens:    if role == 'system' {
			compaction_system(raw, text)!
		} else {
			compaction_estimate(chars)
		}
		usage:     if role == 'assistant' { compaction_usage(raw)! } else { 0 }
		entry_id:  entry_id
	}
}

pub fn compaction_estimate_message_tokens(raw json2.Any) !i64 {
	mut budget := CompactionBudget{}
	budget.compaction_accept(raw, 0)!
	return compaction_message(raw, 0)!.tokens
}

// Pi slices at 2,000 UTF-16 units. Preserve a whole Unicode scalar when
// the boundary would otherwise leave an unpaired surrogate.
fn compaction_truncate(text string) string {
	units := compaction_units(text)
	if units <= 2000 { return text }
	mut used := 0
	mut at := 0
	for at < text.len {
		n := if text[at] >= 0xf0 { 2 } else { 1 }
		if used + n > 2000 { break }
		used += n
		at += utf8_char_len(text[at])
	}
	return text[..at] + '\n\n[... ' + (units - used).str() + ' more characters truncated]'
}

pub fn compaction_serialize_conversation(messages []json2.Any) !string {
	if messages.len > compaction_limit { return error('Compaction message limit exceeded') }
	mut budget := CompactionBudget{}
	mut parts := []string{}
	for raw in messages {
		budget.compaction_accept(raw, 0)!
		message := compaction_message(raw, 0)!
		content := message.text.join('\n')
		match message.role {
			'user' {
				if content.len > 0 { parts << '[User]: ' + content }
			}
			'assistant' {
				if message.text.len > 0 { parts << '[Assistant]: ' + content }
				if message.calls.len > 0 {
					parts << '[Assistant tool calls]: ' + message.calls.map(it.display).join('; ')
				}
			}
			'toolResult' {
				if content.len > 0 { parts << '[Tool result]: ' + compaction_truncate(content) }
			}
			else {}
		}
	}
	return parts.join('\n\n')
}

// Accept a completed, non-empty text summary only. Do not reflect a
// provider's errorMessage into a diagnostic.
pub fn compaction_summary_text(raw json2.Any) !string {
	mut budget := CompactionBudget{}
	budget.compaction_accept(raw, 0)!
	message := compaction_message(raw, 0)!
	if message.role != 'assistant' || str_field(raw.as_map(), 'stopReason') != 'stop' || message.calls.len > 0 {
		return error('Incomplete compaction summary')
	}
	summary := message.text.join('\n').trim(' \t\r\n\v\f\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000\ufeff')
	if summary == '' { return error('Empty compaction summary') }
	return summary
}
