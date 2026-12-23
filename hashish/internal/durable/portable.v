module durable

import hashish.internal.contracts
import hashish.internal.model { field, sha, str_field, valid_digest }
import json2
import strings

pub const portable_format = 'pi.durable.jsonl.v1'
const invalid_transcript = 'Invalid Vroom transcript'
const transcript_limit = 'Export limited to 4096 messages and 4 MiB'
const transcript_line_limit = 32768

// Use application data entries, never model instructions or invented provider
// identities. IDs in this standalone root are independent of live room IDs.
fn portable_entry(id int, kind string, data map[string]json2.Any) json2.Any {
	return {
		'type':  json2.Any('entry')
		'value': json2.Any({
			'id':             json2.Any(id)
			'conversationId': json2.Any(1)
			'kind':           json2.Any(kind)
			'data':           json2.Any(data)
		})
	}
}

fn portable_commit(seq int, writes []json2.Any) !string {
	return jsonl_line({
		'format': json2.Any(1)
		'type':   json2.Any('commit')
		'seq':    json2.Any(seq)
		'writes': json2.Any(writes)
	})!
}

struct TranscriptWriter {
mut:
	count   int
	body    strings.Builder = strings.new_builder(1024)
	content strings.Builder = strings.new_builder(1024)
}

// Length framing keeps embedded newlines unambiguous and makes the digest
// independent of host line endings and JSON escape choices.
fn frame_message(mut content strings.Builder, role string, text string) {
	content.write_string(role + ' ' + text.len.str() + '\n')
	content.write_string(text)
}

fn (mut w TranscriptWriter) append(role string, text string) ! {
	if role !in ['user', 'assistant'] || !text_ok(text, 4096, true) {
		return error(invalid_transcript)
	}
	line := portable_commit(w.count + 2, [portable_entry(w.count + 3, 'vroom.message', {
		'role': json2.Any(role)
		'text': json2.Any(text)
	})])!
	if !contracts.portable_fits(w.count + 1, w.body.len, line.len) {
		return error(transcript_limit)
	}
	w.body.write_string(line)
	frame_message(mut w.content, role, text)
	w.count++
}

fn (mut w TranscriptWriter) finish() !string {
	header := portable_commit(1, [
		json2.Any({
			'type':  json2.Any('conversation')
			'value': json2.Any({
				'id': json2.Any(1)
			})
		}),
		portable_entry(2, 'vroom.transcript', {
			'version':  json2.Any(1)
			'messages': json2.Any(w.count)
			'digest':   json2.Any(sha(w.content.str()))
		}),
	])!
	if !contracts.portable_fits(w.count, w.body.len, header.len) { return error(transcript_limit) }
	return header + w.body.str()
}

// Read the exact same committed message projection as Browse messages.
// A later reset, rename or append cannot move the cut between pages.
pub fn export_transcript(root string, product string, id string, revision int) !json2.Any {
	if revision < 1 { return error('Expected an export revision') }
	mut writer := TranscriptWriter{}
	mut total := -1
	mut source := ''
	mut last := 0
	for {
		page := transcript_page(root, product, id, {
			'atRevision': json2.Any(revision)
			'minEntry':   json2.Any(writer.count + 1)
			'order':      json2.Any('ascending')
			'limit':      json2.Any(100)
		})!.as_map()
		count := number(field(page, 'total'))!
		if count > contracts.portable_max_messages { return error(transcript_limit) }
		if total < 0 { total = count }
		items := field(page, 'items').as_array()
		if count != total || number(field(page, 'revision'))! != revision
			|| (items.len == 0 && writer.count != total) {
			return error(invalid_transcript)
		}
		for raw in items {
			item := raw.as_map()
			origin := str_field(item, 'sourceId')
			point := number(field(item, 'revision'))!
			if number(field(item, 'id'))! != writer.count + 1 || (source == origin && point <= last) {
				return error(invalid_transcript)
			}
			writer.append(str_field(item, 'role'), str_field(item, 'message'))!
			source = origin
			last = point
		}
		if writer.count == total { break }
		if writer.count > total { return error(invalid_transcript) }
	}
	return {
		'id':       json2.Any(id)
		'product':  json2.Any(product)
		'revision': json2.Any(revision)
		'format':   json2.Any(portable_format)
		'entries':  json2.Any(total)
		'jsonl':    json2.Any(writer.finish()!)
	}
}

fn portable_data(write json2.Any, id int, kind string) !map[string]json2.Any {
	op := write.as_map()
	entry := field(op, 'value').as_map()
	data := field(entry, 'data')
	if op.len != 2 || str_field(op, 'type') != 'entry' || entry.len != 4
		|| number(field(entry, 'id'))! != id || number(field(entry, 'conversationId'))! != 1
		|| str_field(entry, 'kind') != kind || data !is map[string]json2.Any {
		return error(invalid_transcript)
	}
	return data.as_map()
}

// Inspect only this closed, sidecar-free profile. Complete bad records
// fail. Ignore a torn final line for prefix accounting, never for success.
// No text from the file is returned, persisted, or treated as a request.
pub fn inspect_transcript(bytes string) !json2.Any {
	if bytes.len > contracts.portable_max_bytes { return error(transcript_limit) }
	mut offset := 0
	mut seq := 0
	mut expected := -1
	mut users := 0
	mut digest := ''
	mut content := strings.new_builder(1024)
	for offset < bytes.len {
		end := bytes.index_after('\n', offset) or { break }
		if end - offset > transcript_line_limit { return error(invalid_transcript) }
		row := jsonl_decode(bytes[offset..end], 'commit')!
		offset = end + 1
		seq++
		if row.len != 4 || number(field(row, 'seq'))! != seq { return error(invalid_transcript) }
		writes := field(row, 'writes').as_array()
		if seq == 1 {
			if writes.len != 2 { return error(invalid_transcript) }
			first := writes[0].as_map()
			conversation := field(first, 'value').as_map()
			if first.len != 2 || str_field(first, 'type') != 'conversation' || conversation.len != 1
				|| number(field(conversation, 'id'))! != 1 {
				return error(invalid_transcript)
			}
			meta := portable_data(writes[1], 2, 'vroom.transcript')!
			expected = number(field(meta, 'messages'))!
			digest = str_field(meta, 'digest')
			if meta.len != 3 || number(field(meta, 'version'))! != 1 || !valid_digest(digest)
				|| expected > contracts.portable_max_messages {
				return error(invalid_transcript)
			}
			continue
		}
		if writes.len != 1 || seq - 1 > expected { return error(invalid_transcript) }
		data := portable_data(writes[0], seq + 1, 'vroom.message')!
		role := str_field(data, 'role')
		text := str_field(data, 'text')
		if data.len != 2 || role !in ['user', 'assistant'] || !text_ok(text, 4096, true) {
			return error(invalid_transcript)
		}
		if role == 'user' { users++ }
		frame_message(mut content, role, text)
	}
	recovered := seq - 1
	status := contracts.portable_state(expected, recovered, offset < bytes.len, sha(content.str()) == digest)
	if status == 0 { return error(invalid_transcript) }
	return {
		'format':            json2.Any(portable_format)
		'complete':          json2.Any(status == 2)
		'expected':          json2.Any(expected)
		'entries':           json2.Any(recovered)
		'userMessages':      json2.Any(users)
		'assistantMessages': json2.Any(recovered - users)
		'completeBytes':     json2.Any(offset)
		'trailingBytes':     json2.Any(bytes.len - offset)
	}
}
