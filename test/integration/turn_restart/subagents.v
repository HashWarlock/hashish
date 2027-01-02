module main

import hashish
import json2
import os

fn structured_answer(input json2.Any, messages []json2.Any) !json2.Any {
	if 'replySchema' !in input.as_map() { return error('Missing reply schema') }
	if messages.len == 1 {
		mark('first')
		return {'answer': json2.Any('About three.')}
	}
	if messages.len != 3 || !messages.last().as_map()['content']!.str().contains('Call the reply tool') {
		return error('Missing or duplicated reminder')
	}
	mark('requested')
	return {
		'calls': json2.Any([
			json2.Any({'id': json2.Any('value'), 'name': 'reply', 'arguments': {'n': json2.Any(3)}}),
			json2.Any({'id': json2.Any('other'), 'name': 'inspect', 'arguments': map[string]json2.Any{}}),
		])
	}
}

fn recover_structured(s hashish.VroomSubagents) ! {
	s.spawn_child('one', hashish.VroomSubagentOptions{
		name: 'reviewer'
		task: 'Count'
		tools: ['inspect']
		once: true
		schema: '{"type":"object","properties":{"n":{"type":"integer"}},"required":["n"]}'
	})!
	for checkpoint in ['reminder', 'proposed', 'archived'] {
		if s.result('one')!.state != 'working' { break }
		s.step(1)!
		if os.args[2] == 'create' { mark(checkpoint) }
	}
	response := s.result('one')!
	if hashish.compact(response.waited()!) != '{"result":{"n":3}}' || s.pending()!.len != 0
		|| s.list(false)!.len != 0 || s.list(true)!.len != 1 {
		return error('Invalid one-shot outcome')
	}
	println('complete')
}

fn recover_subagents() ! {
	host := hashish.VroomSubagentHost{
		product:   'billing'
		room:      '00000000-0000-0000-0000-000000000123'
		principal: 'sha256:' + 'c'.repeat(64)
		models:    ['demo']
		version:   1
		authorize: fn (_ hashish.VroomSubagentCheck) hashish.VroomSubagentGrant {
			return hashish.VroomSubagentGrant{
				member:     true
				approved:   true
				active:     true
				live:       true
				use:        true
				enabled:    true
				generation: 1
				expires_ms: 4102444800000
			}
		}
		generate:  fn (agent hashish.VroomSubagentAddress, input json2.Any) !json2.Any {
			if agent.id != 1 || agent.name != 'reviewer' { return error('Unexpected child') }
			messages := input.as_map()['messages']!.as_array()
			if os.args[4] == 'structured' { return structured_answer(input, messages)! }
			if messages.len == 1 {
				mark('model')
				return {
					'calls': json2.Any([json2.Any({
						'id':        json2.Any('only')
						'name':      'inspect'
						'arguments': map[string]json2.Any{}
					})])
				}
			}
			if messages.len != 3 { return error('Unexpected transcript') }
			mark('answer')
			return {
				'answer': json2.Any('Billing approved')
			}
		}
	}
	tools := [hashish.VroomSubagentTool{
		name:        'inspect'
		version:     1
		replay_safe: true
		accept:      fn (args json2.Any) bool { return args.as_map().len == 0 }
		execute:     fn (_ hashish.VroomSubagentAddress, key string, _ json2.Any) !string {
			path := os.join_path(os.args[1], 'operation')
			if !os.exists(path) {
				os.write_file(path, key)!
				println('applied')
			} else if os.read_file(path)! != key {
				return error('Replay changed the operation id')
			}
			mark('tool')
			return 'Ready'
		}
	}]
	s := hashish.open_vroom_subagents(os.args[1], 'children', os.args[2], 'billing', host, tools)!
	defer { s.close() }
	if os.args[4] == 'structured' { return recover_structured(s) }
	s.spawn_child('one', hashish.VroomSubagentOptions{ name: 'reviewer', task: 'Check Billing', tools: ['inspect'] })!
	mark('registered')
	response := s.run('one', 3)!
	if response.text != 'Billing approved' || s.list(false)!.len != 1 {
		return error('Wrong answer')
	}
	reports := s.pending()!
	if reports.len > 0 {
		if reports.len != 1 || reports[0].text != response.text { return error('Wrong delivery') }
		mark('report')
		s.acknowledge(reports[0].key)!
		mark('ack')
	}
	println('complete')
}
