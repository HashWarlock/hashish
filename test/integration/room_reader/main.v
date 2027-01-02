// Synthetic, single-room phone accessibility fixture. The real canvas
// serializes handler calls, enforces the loopback origin and owns the key.
module main

import hashish.internal.canvas
import hashish.internal.model
import json2
import os
import time

struct Session {
	example bool
mut:
	id      string
	request string
	retry   bool
}

struct Reader {
	session &Session = &Session{}
}

const title = 'Queue reliability'
const denied = 'Only the reader test is available.'

fn (s Session) summary() map[string]json2.Any {
	rows := if s.example { 4 } else { 0 }
	return {
		'id':           json2.Any(s.id)
		'product':      'dispatch'
		'title':        title
		'updatedAt':    '2026-01-01T00:00:00Z'
		'revision':     if s.example { rows } else { 1 }
		'archived':     false
		'activeTasks':  0
		'messageCount': rows
		'pinCount':     0
	}
}

fn (s Session) view() !json2.Any {
	mut rooms := []json2.Any{}
	if s.id != '' {
		rooms << json2.Any(s.summary())
	}
	// Only static values and a validated UUID appear in this fixture.
	rights := if s.example {
		'["map.view","vroom.read"]'
	} else {
		'["map.view","vroom.read","vroom.write","vroom.context"]'
	}
	return model.parse_json('{
		"products":[{"id":"dispatch","name":"Dispatch","owner":"Asha","description":"Reader test",
		"catalogDigest":"${model.sha('catalog')}","discussionDigest":"${model.sha('discussion')}",
		"user":"${model.sha('reader')}","comments":[],"providers":[],"vrooms":${model.encode(rooms)},
		"permissions":${rights},
		"nodes":[{"id":"component:queue","title":"Queue","kind":"component","hash":"${model.sha('queue')}"},
		{"id":"product:dispatch","title":"Dispatch","kind":"product","hash":"${model.sha('product')}"}]}],
		"index":{"root":"${model.sha('index')}","total":0,"matched":0,"items":[]},
		"layout":{"editable":false,"connections":[],"positions":[{"id":"dispatch","x":0,"y":0,"revision":1}]}
	}')!
}

fn (r Reader) handle(request map[string]json2.Any) !json2.Any {
	tool := model.str_field(request, 'tool')
	mut s := r.session
	if tool == 'map.view' {
		return s.view()!
	}
	if model.str_field(request, 'product') != 'dispatch' {
		return error(denied)
	}
	args := model.field(request, 'args').as_map()
	id := model.str_field(args, 'id')
	revision := model.encode(model.field(args, 'revision'))
	if s.example {
		if tool == 'vroom.read' && args.len == 1 && id == s.id {
			return transcript_example(s)
		}
		return error(denied)
	}
	if tool == 'vroom.write' && s.id == '' && args.len == 5 && model.valid_uuid(id)
		&& model.valid_uuid(model.str_field(args, 'requestId')) && revision == '0'
		&& model.str_field(args, 'action') == 'create' {
		if model.str_field(args, 'title') != title {
			return error('Use the test title “Queue reliability”.')
		}
		s.id = id
		s.request = model.str_field(args, 'requestId')
		return {
			'id':        json2.Any(id)
			'requestId': s.request
			'revision':  1
		}
	}
	if s.id == '' || s.id != id {
		return error(denied)
	}
	if tool == 'vroom.read' && args.len == 1 {
		mut room := s.summary()
		room['tasks'] = []json2.Any{}
		room['pins'] = []json2.Any{}
		room['entries'] = [json2.Any({
			'action':    json2.Any('create')
			'title':     title
			'actor':     'mapper@' + model.sha('reader')
			'at':        '2026-01-01T00:00:00Z'
			'requestId': s.request
			'revision':  1
		})]
		return room
	}
	if tool == 'vroom.context' && args.len == 2 && revision == '1' {
		if !s.retry {
			s.retry = true
			return error('Context changed. Try again.')
		}
		return model.parse_json('{"id":"${s.id}","product":"dispatch","revision":1,
			"entries":[],"rules":[],"omitted":0,"stale":[],"bytes":13,"digest":"${model.sha('Bounded queue')}",
			"evidence":[{"title":"Queue","snippet":"Bounded queue"}]}')!
	}
	return error(denied)
}

fn main() {
	start := time.new_stopwatch()
	viewer := if os.args.len == 2 && os.args[1] == '--transcript' {
		Reader{ session: &Session{ example: true, id: example_id } }
	} else {
		Reader{}
	}
	canvas.serve_managed(viewer, none, canvas.Lifecycle{
		ready: fn (port int, key string) ! {
			println('http://127.0.0.1:${port}/#${key}')
			flush_stdout()
		}
		poll:  fn [start] () !bool {
			return start.elapsed() < 15 * time.minute
		}
	}) or {
		eprintln('Unable to start the local reader test.')
		exit(1)
	}
}
