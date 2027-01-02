module roomsearch

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { field, str_field }
import hashish.internal.schema { schema_integer }
import json2
import math

struct Spoken {
	entry i64
	role  string
	at    i64
	text  string
}

// Roam harness/contract.ts saidParts excludes the sender, an optional
// injected chat digest and the expansion blocks appended by mentions.
fn said(parts []json2.Any, record map[string]json2.Any) ?[]json2.Any {
	data := field(record, 'data')
	if data !is map[string]json2.Any { return none }
	first := if 'chat' in data { 2 } else { 1 }
	mut end := parts.len
	if 'mentions' in data {
		mentions := field(data, 'mentions')
		if mentions !is []json2.Any { return none }
		for mention in mentions {
			if mention !is map[string]json2.Any { return none }
			count, status := schema_integer(field(mention, 'blocks'))
			if status != 0 || count < 0 || count > end - first { return none }
			end -= int(count)
		}
	}
	if end <= first { return none }
	return parts[first..end]
}

// Only the first model message is spoken text. A skipped record still
// contributes to both the watermark and the source prefix commitment.
fn spoken(value json2.Any) ?Spoken {
	if value !is map[string]json2.Any { return none }
	raw := field(value, 'model')
	if raw !is []json2.Any { return none }
	messages := raw.as_array()
	if messages.len == 0 || messages[0] !is map[string]json2.Any {
		return none
	}
	first := messages[0].as_map()
	speaker := str_field(first, 'role')
	kind := str_field(value, 'kind')
	input := kind == 'pi.harness.input'
	if !((speaker == 'user' && (input || kind == 'pi.user')) || (speaker == 'assistant' && kind == 'pi.assistant')) {
		return none
	}
	content := field(first, 'content')
	mut text := ''
	if content is string {
		text = content
	} else if content is []json2.Any {
		parts := if input { said(content, value)? } else { content }
		mut lines := []string{}
		for part in parts {
			if part is map[string]json2.Any && str_field(part, 'type') == 'text' {
				lines << str_field(part, 'text')
			}
		}
		text = lines.join('\n\n')
	}
	if text == '' || text.runes().all(query_space(it)) { return none }
	timestamp := field(first, 'timestamp').f64()
	if timestamp < -9007199254740991 || timestamp > 9007199254740991 { return none }
	return Spoken{field(value, 'id').i64(), speaker, i64(math.floor(timestamp + 0.5)), text}
}

// Consume one part of a buffered page. Do not read a long transcript
// again when the next message would exceed the transfer budget.
fn history_batch(held Bookmark, page durable.LocalPage, start int) (HistoryBatch, int) {
	mut messages := []Spoken{}
	mut size := i64(0)
	mut through := held.through
	mut marker := held.marker
	mut next := start
	for i in start .. page.entries.len {
		entry := page.entries[i]
		if item := spoken(entry) {
			if contracts.search_flush(size, item.text.len) { break }
			messages << item
			size += item.text.len
		}
		through = field(entry.as_map(), 'id').i64()
		marker = page.marks[i]
		next++
	}
	return HistoryBatch{held, through, marker, messages}, next
}
