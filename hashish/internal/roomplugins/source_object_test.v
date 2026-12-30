module roomplugins

import hashish.internal.model
import json2
import os
import rand

// Private test bridge. Only the test runner runs callbacks from the Pi
// tree. The V process has a private temporary base and no package loader.
fn source_test_control(root string) !SourceControl {
	return source_control(root, 'test', model.sha('ann'), 100, fn () i64 {
		return 1
	}, fn () i64 {
		return 1000
	})!
}

fn source_test_step(host SourceControl, line string) !string {
	req := model.parse_json(line)!
	data := source_value(req, 'data')
	op := source_text(req, 'op')
	id := source_value(req, 'id').i64()
	mut task := i64(0)
	match op {
		'observe' { host.observe(model.encode(data))! }
		'call' { task = host.call(source_text(req, 'name'), model.encode(data))! }
		'tick' { host.tick()! }
		'abandon' { host.abandon(id) }
		'settle' { host.settle(id, model.encode(data))! }
		'close' { host.close() }
		else { return error(source_invalid) }
	}
	mut actions := []json2.Any{}
	for {
		work := host.pull() or { break }
		actions << json2.Any({
			'id':   json2.Any(work.id)
			'task': work.task
			'kind': work.kind
			'body': model.parse_json(work.body)!
		})
	}
	mut status := json2.Any(json2.null)
	if op != 'close' { status = model.parse_json(host.status()!)! }
	return model.encode({
		'task':    json2.Any(task)
		'actions': actions
		'status':  status
	})
}

fn test_source_object_host() ! {
	if os.getenv('HASHISH_SOURCE_REPLAY') != '1' {
		root := os.join_path(os.temp_dir(), 'control-object-' + rand.uuid_v4())
		defer { os.rmdir_all(root) or {} }
		host := source_test_control(root)!
		defer { host.close() }
		host.observe('{"kind":"ready","sources":[],"plugins":[]}')!
		task := host.call('list', '{}')!
		item := host.pull() or { return error('Expected listing') }
		assert item.task == task && item.kind == 'answer' && item.body == '[]'
		return
	}
	host := source_test_control(os.getenv('HASHISH_SOURCE_TEST_ROOT'))!
	defer { host.close() }
	println('{"ready":true}')
	flush_stdout()
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		reply := source_test_step(host, line.trim_space()) or {
			println(model.encode({
				'error': json2.Any(err.msg())
			}))
			flush_stdout()
			continue
		}
		println(reply)
		flush_stdout()
	}
}
