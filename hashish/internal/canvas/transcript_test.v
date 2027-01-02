module canvas

import hashish.internal.model { encode, field, parse_json, str_field }
import json2

const transcript_room = '00000000-0000-0000-0000-000000000094'

fn transcript_read() map[string]json2.Any {
	return {
		'product': json2.Any('dispatch')
		'tool':    'vroom.read'
		'args':    {
			'id': json2.Any(transcript_room)
		}
	}
}

fn transcript_case(entries []json2.Any) json2.Any {
	return {
		'product':  json2.Any('dispatch')
		'id':       transcript_room
		'revision': 6
		'entries':  entries
	}
}

fn test_quote_blocks_are_scoped_to_the_exact_authorized_snapshot() ! {
	rows := parse_json('[
		{"action":"message","message":"> [Text](link)","revision":1,"inherited":true},
		{"action":"message","message":"Hi\\n> **two**\\nOk","revision":1},
		{"action":"respond","message":"> assistant"},
		{"action":"message","message":"> document","document":{"path":"a"}},
		{"action":"preview","message":"> private"},
		{"action":"generate","message":"~~~\\n> code\\n~~~"},
		{"action":"reset","message":"> next"},
		{"action":"message","message":"3 > 2"}
	]')!.as_array()
	room := transcript_case(rows)
	before := encode(room)
	request := transcript_read()
	assert encode(transcript_view(request, room, false)) == before
	assert encode(transcript_view(request, json2.Any('denied'), true)) == '"denied"'
	view := transcript_view(request, room, true).as_map()
	assert view.len == 3
	assert str_field(view, 'view') == 'transcript-1'
	assert encode(field(view, 'snapshot')) == before
	assert encode(room) == before
	messages := field(view, 'messages').as_array()
	assert messages.map(field(it.as_map(), 'index').int()) == [6, 1, 0]
	assert field(messages.last().as_map(), 'blocks').as_array()[0].as_map()['text']! == json2.Any('Text')
	assert field(messages[1].as_map(), 'blocks').as_array().len == 3
	assert !encode(messages).contains('private')
	for text in [
		'{"product":"other","tool":"vroom.read","args":{"id":"${transcript_room}"}}',
		'{"product":"dispatch","tool":"vroom.read","args":{"id":"00000000-0000-0000-0000-000000000095"}}',
		'{"product":"dispatch","tool":"vroom.read","args":{"id":"${transcript_room}","since":1}}',
		'{"product":"dispatch","tool":"vroom.read","args":{"id":"${transcript_room}","exportRevision":1}}',
		'{"product":"dispatch","tool":"vroom.context","args":{"id":"${transcript_room}"}}',
	] {
		assert encode(transcript_view(parse_json(text)!.as_map(), room, true)) == before
	}
	println('PASS scoped quotes, inherited revisions, document and model exclusions, watch and export isolation')
}

fn quoted_entry(text string) json2.Any {
	return {
		'action':  json2.Any('message')
		'message': text
	}
}

fn test_budget_falls_back_to_raw_text_without_losing_entries() {
	for count in [1, 64, 65] {
		mut entries := []json2.Any{}
		for _ in 0 .. count { entries << quoted_entry('> ' + 'a'.repeat(4094)) }
		entries << quoted_entry('> ' + 'b'.repeat(4095))
		room := transcript_case(entries)
		projected := transcript_view(transcript_read(), room, true).as_map()
		added := field(projected, 'messages').as_array()
		assert added.len == if count == 65 { 64 } else { count }
		assert field(added.first().as_map(), 'index').int() == count - 1
		assert field(field(projected, 'snapshot').as_map(), 'entries').as_array().len == count + 1
	}
	room := transcript_case([quoted_entry('> older'), quoted_entry('>a\nb\n'.repeat(512)),
		quoted_entry('>c\nd\n'.repeat(512))])
	added := field(transcript_view(transcript_read(), room, true).as_map(), 'messages').as_array()
	assert added.len == 2
	assert field(added.last().as_map(), 'index').int() == 1
	println('PASS bounded quote projection and complete snapshot at byte and block limits')
}
