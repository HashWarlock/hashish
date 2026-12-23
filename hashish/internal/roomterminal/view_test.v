module roomterminal

import hashish.internal.chord
import json2

const fixture_room = '12345678-0000-7000-8000-000000000001'

fn message(id int, role string, text string) json2.Any {
	return {
		'id':       json2.Any(id)
		'role':     role
		'message':  text
		'sourceId': 'source-private'
		'actor':    'must-not-leak'
	}
}

fn sample(messages []json2.Any, total int) json2.Any {
	return {
		'id':       json2.Any(fixture_room)
		'revision': 53
		'items':    messages
		'total':    total
	}
}

fn test_text_only_view_discards_host_controls_and_metadata() ! {
	text := '   Warm\n\tup \x1b[31mred\x1b[0m\x1b]0;invisible\x07 \u202etext\u2028✓ \u009b\x7f'
	view := sample([message(1, 'assistant', text), message(2, 'user', '✓'.repeat(181))], 2)
	plain := render(view, false, true)!
	assert plain.split_into_lines().len == 5
	assert plain.contains('1  assistant  Warm up red text ✓\n')
	assert plain.contains('2  user  ' + '✓'.repeat(180) + '…\n')
	for forbidden in ['must-not-leak', 'source-private', '\x1b', 'invisible', '\u009b', '\x7f',
		'\u202e'] {
		assert !plain.contains(forbidden)
	}
	for truecolor in [false, true] {
		styled := render(view, true, truecolor)!
		assert styled.count('\x1b') == 2
		unchanged := chord.filter_output(styled)! == styled
		assert unchanged
		stripped := chord.sanitize_output(styled) == plain
		assert stripped
	}
	assert snippet('\t\n', 180)! == '[empty]'
	assert snippet('first\rsecond\r\nthird', 180)! == 'first second third'
	assert snippet('\u009b31mred\u009b0m', 180)! == 'red'
	assert snippet('a\u009d0;hidden\u009cb', 180)! == 'ab'
	assert snippet('👩‍💻 · café', 180)! == '👩‍💻 · café'
}

fn test_directory_is_bounded_and_uses_only_the_closed_fields() ! {
	mut rows := []json2.Any{}
	for i in 0 .. 35 {
		rows << json2.Any({
			'id':       json2.Any(fixture_room)
			'archived': i == 3
			'title':    'Title ' + i.str()
			'message':  'private'
		})
	}
	answer := render(json2.Any({
		'vrooms': json2.Any(rows)
	}), false, false)!
	assert answer.contains('Showing 20 of 35 rooms')
	assert answer.contains('archived  Title 3\n')
	assert answer.ends_with('active  Title 19\n')
	assert !answer.contains('private')
	assert !answer.contains('Title 20')
	assert answer.count(fixture_room) == 20
	assert snippet('á'.repeat(121), 120)! == 'á'.repeat(120) + '…'
	assert snippet('a'.repeat(179) + ' later', 180)! == 'a'.repeat(179) + '…'
}

fn test_terminal_pages_require_last_twenty_contiguous_messages_in_order() ! {
	mut messages := []json2.Any{}
	for id in 13 .. 33 {
		messages << message(id, 'user', 'ok')
	}
	value := render(sample(messages, 32), false, false)!
	assert value.contains('Showing 20 of 32 messages\n\n13  user  ok\n')
	assert value.ends_with('32  user  ok\n')
	empty := render(sample([], 0), false, false)!
	assert empty.contains('Showing 0 of 0 messages')
	for denied in [sample(messages, 33), sample(messages[..19], 32),
		sample([message(1, 'tool', 'private')], 1), sample([message(1, 'user', 'x'.repeat(4097))], 1),
		sample([message(1, 'user', [u8(0xff)].bytestr())], 1), json2.Any({
			'vrooms': json2.Any(23)
		}), json2.Any({
			'vrooms': json2.Any([json2.Any({
				'id': json2.Any('invalid')
			})])
		})] {
		if _ := render(denied, false, false) {
			assert false
		}
	}
}
