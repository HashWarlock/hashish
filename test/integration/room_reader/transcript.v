module main

import hashish.internal.model
import json2

// Read-only data for the real canvas route. The default phone fixture
// continues to start empty and exercise creation and context recovery.
const example_id = '2114a90c-6bd5-4cc4-a8d4-99fac91ba963'

fn transcript_example(s Session) json2.Any {
	mut room := s.summary()
	mut rows := []json2.Any{}
	for index, message in [
		'> **Queue** [policy](private)\n> \x60read_me\x60 🧪\n\nWho owns the handoff?',
		'```text\n> code stays literal\n```',
		'Before\n> <img src=x onerror=alert(1)>\nAfter',
		'> Assistant output stays literal.',
	] {
		reply := index == 3
		rows << json2.Any({
			'action':   json2.Any(if reply { 'respond' } else { 'message' })
			'role':     if reply { 'assistant' } else { 'user' }
			'message':  message
			'revision': index + 1
			'actor':    'mapper@' + model.sha('reader')
			'model':    'local'
			'provider': 'Synthetic'
			'at':       '2026-01-01T00:00:00Z'
		})
	}
	room['entries'] = rows
	room['tasks'] = []json2.Any{}
	room['pins'] = []json2.Any{}
	return room
}
