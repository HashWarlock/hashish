module durable

// Render one already-selected, committed page of Pi history. Keep the
// calling conversation fixed and never return raw records to the model.
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.roomfs
import hashish.internal.schema { schema_integer }
import json2
import time

const quote_denied = 'Conversation history unavailable'

pub struct HistoryScope {
pub:
	principal    string
	product      string
	room         string
	conversation i64
}

pub struct HistoryGrant {
pub:
	member     bool
	active     bool
	read       bool
	generation i64
	expires_ms i64
}

fn (g HistoryGrant) permits_history(issued i64, initial HistoryGrant) bool {
	return contracts.facet_grant(g.member, g.active, g.read, issued, time.now().unix_milli(),
		initial.generation, g.generation, initial.expires_ms, g.expires_ms)
}

pub fn history_excerpts(scope HistoryScope, authorize fn (HistoryScope) HistoryGrant,
	load fn (HistoryScope) ![]json2.Any) !json2.Any {
	if !model.valid_principal(scope.principal) || !roomfs.valid_product(scope.product)
		|| !roomfs.valid_room(scope.room) || scope.conversation < 1 || scope.conversation > compaction_safe {
		return error(quote_denied)
	}
	issued := time.now().unix_milli()
	first := authorize(scope)
	if !first.permits_history(issued, first) { return error(quote_denied) }
	rows := load(scope) or { return error(quote_denied) }
	page := render_history(scope.conversation, rows) or { return error(quote_denied) }
	if !authorize(scope).permits_history(issued, first) { return error(quote_denied) }
	return page
}

// Pi charges UTF-16 units. Preserve a complete code point at a cut.
fn quote_clip(text string, limit int) string {
	mut used := 0
	mut i := 0
	for i < text.len {
		next := if text[i] >= 0xf0 { 2 } else { 1 }
		if next > limit - used { break }
		i += utf8_char_len(text[i])
		used += next
	}
	return text[..i]
}

fn history_author(record map[string]json2.Any) !string {
	data := field(record, 'data').as_map()
	if str_field(record, 'kind') != 'pi.harness.input' && str_field(data, 'harness') != 'drawn' {
		return ''
	}
	author := field(data, 'author').as_map()
	prefix := match str_field(author, 'kind') {
		'person' { '' }
		'agent' { 'session ' }
		'subagent' { 'subagent ' }
		'plugin' { 'plugin ' }
		'conversation' {
			if field(author, 'main').bool() { 'main ' } else { 'subagent ' }
		}
		else { return error(quote_denied) }
	}
	name := str_field(author, 'name')
	if name == '' { return error(quote_denied) }
	return quote_clip(prefix + name, 300)
}

fn quoted_user(record map[string]json2.Any, content json2.Any, attributed bool) !string {
	if content is string {
		if attributed { return error(quote_denied) }
		return content
	}
	if content !is []json2.Any { return error(quote_denied) }
	mut start := 0
	mut end := content.len
	if attributed {
		data := field(record, 'data').as_map()
		harness := str_field(record, 'kind') == 'pi.harness.input'
		mut blocks := 0
		if harness && 'mentions' in data {
			mentions := field(data, 'mentions')
			if mentions !is []json2.Any { return error(quote_denied) }
			for mention in mentions {
				n, outside := schema_integer(field(mention.as_map(), 'blocks'))
				if outside != 0 || n < 0 || n > content.len - blocks { return error(quote_denied) }
				blocks += int(n)
			}
		}
		start, end = contracts.quote_content_range(content.len, harness && 'chat' in data, blocks)
		if start < 0 { return error(quote_denied) }
	}
	mut parts := []string{}
	for block in content[start..end] {
		part := block.as_map()
		match str_field(part, 'type') {
			'text' {
				if str_field(part, 'text') != '' { parts << str_field(part, 'text') }
			}
			'image' { parts << '[image]' }
			else { return error(quote_denied) }
		}
	}
	return parts.join('\n')
}

fn quoted_assistant(content json2.Any, results map[string]bool) !string {
	if content !is []json2.Any { return error(quote_denied) }
	mut parts := []string{}
	for block in content {
		part := block.as_map()
		match str_field(part, 'type') {
			'text' {
				if str_field(part, 'text') != '' { parts << str_field(part, 'text') }
			}
			'thinking' { parts << '[thinking]' }
			'toolCall' {
				id := str_field(part, 'id')
				name := str_field(part, 'name')
				if id == '' || name == '' { return error(quote_denied) }
				state := if id !in results {
					''
				} else if results[id] {
					', failed'
				} else {
					', done'
				}
				parts << '[tool: ${name}${state}]'
			}
			else { return error(quote_denied) }
		}
	}
	return parts.join('\n')
}

fn history_line(record map[string]json2.Any, results map[string]bool) !(string, string, string) {
	kind := str_field(record, 'kind')
	if kind == 'pi.compaction' { return 'marker', '', '[context compacted here]' }
	messages := field(record, 'model').as_array()
	first := messages[0] or { json2.Any(json2.null) }
	msg := first.as_map()
	role := str_field(msg, 'role')
	content := field(msg, 'content')
	if kind == 'pi.reset' {
		if role == 'user' {
			return 'marker', '', '[new context, handoff]\n' + quoted_user(record, content, false)!
		}
		return 'marker', '', '[new context]'
	}
	if role == 'user' {
		author := history_author(record)!
		return role, author, quoted_user(record, content, author != '')!
	}
	if role == 'assistant' {
		text := quoted_assistant(content, results)!
		if text != '' { return role, '', text }
	}
	return '', '', ''
}

fn render_history(conversation i64, records []json2.Any) !json2.Any {
	if records.len > 220 { return error(quote_denied) }
	mut previous := i64(0)
	mut results := map[string]bool{}
	mut budget := CompactionBudget{}
	for raw in records {
		budget.compaction_accept(raw, 0)!
		row := raw.as_map()
		source, bad_source := schema_integer(field(row, 'conversationId'))
		id, bad_id := schema_integer(field(row, 'id'))
		if bad_source != 0 || bad_id != 0 || !contracts.history_entry_allowed(conversation, source, previous, id) {
			return error(quote_denied)
		}
		previous = id
		for m in field(row, 'model').as_array() {
			msg := m.as_map()
			if str_field(msg, 'role') == 'toolResult' {
				results[str_field(msg, 'toolCallId')] = field(msg, 'isError').bool()
			}
		}
	}
	mut entries := []json2.Any{}
	mut left := 50000
	mut page := map[string]json2.Any{}
	for raw in records {
		row := raw.as_map()
		role, author, text := history_line(row, results)!
		if role == '' { continue }
		id := field(row, 'id').i64()
		sender := if author != '' { ' (${author})' } else { '' }
		prefix := compaction_units('#${id} ${role}${sender}: ')
		units := compaction_units(text)
		take := contracts.quote_take(left, prefix, units, entries.len == 0)
		if take == -2 { return error(quote_denied) }
		if take == -1 {
			page['omitted'] = id
			page['truncated'] = true
			break
		}
		mut entry := {
			'entry': json2.Any(id)
			'role':  json2.Any(role)
			'text':  json2.Any(quote_clip(text, take))
		}
		if author != '' { entry['author'] = author }
		entries << json2.Any(entry)
		left -= take + prefix + 1
		if take != units { page['truncated'] = true }
	}
	if 'truncated' !in page { page['truncated'] = false }
	page['entries'] = entries
	return json2.Any(page)
}
