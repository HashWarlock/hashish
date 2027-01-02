module canvas

// Pi transcript/rows/user-row.tsx (MIT, docs/vroom/PI-LICENSE).
// Supplement a successfully authorized reader response only. Index the
// exact input array, since inherited rows can share a revision number.
import hashish.internal.contracts
import hashish.internal.model { field, str_field, valid_uuid }
import hashish.internal.roomtranscript
import json2

fn transcript_view(request map[string]json2.Any, result json2.Any, opted bool) json2.Any {
	if !opted || result !is map[string]json2.Any || str_field(request, 'tool') != 'vroom.read' {
		return result
	}
	args := field(request, 'args').as_map()
	id := str_field(args, 'id')
	product := str_field(request, 'product')
	entries := field(result, 'entries')
	if !contracts.transcript_projection(opted, args.len == 1 && 'id' in args,
		product != '' && product == str_field(result, 'product'),
		valid_uuid(id) && id == str_field(result, 'id'), entries is []json2.Any) {
		return result
	}
	// A full room can have a long history. Bound the extra work and wire
	// size per read, newest first. Other rows retain their literal text.
	rows := entries.as_array()
	mut remaining := 262144
	mut budget := 2048
	mut messages := []json2.Any{}
	for index := rows.len - 1; index >= 0 && budget > 0 && remaining > 0; index-- {
		row := rows[index].as_map()
		text := str_field(row, 'message')
		action := str_field(row, 'action')
		if !contracts.transcript_candidate(action in ['message', 'generate', 'reset'],
			'document' in row, text.contains('>'), text.len, remaining) {
			continue
		}
		remaining -= text.len
		parts := roomtranscript.message_parts(text)
		if !contracts.transcript_blocks(parts.any(it.kind == 'quote'), parts.len, budget) {
			continue
		}
		mut blocks := []json2.Any{cap: parts.len}
		for part in parts {
			quote := part.kind == 'quote'
			words := if quote { roomtranscript.plain_text(part.text) } else { part.text }
			blocks << json2.Any({
				'quote': json2.Any(quote)
				'text':  words
			})
		}
		budget -= parts.len
		messages << json2.Any({
			'index':  json2.Any(index)
			'blocks': blocks
		})
	}
	if messages.len == 0 { return result }
	return {
		'view':     json2.Any('transcript-1')
		'snapshot': result
		'messages': messages
	}
}
