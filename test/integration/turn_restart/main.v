module main

// Synthetic host for the process-loss test. The parent kills this process
// at a selected callback or immediately after a successful commit.
import hashish
import json2
import os
import time

fn mark(name string) {
	println(name)
	if os.args[3] == name {
		println('held')
		flush_stdout()
		time.sleep(60 * time.second)
		exit(2)
	}
}

fn main() {
	if os.args.len == 5 && os.args[4] == 'coding' {
		recover_coding() or { exit(1) }
		return
	}
	if os.args.len == 5 && os.args[4] in ['subagents', 'structured', 'messenger'] {
		recover_subagents() or { exit(1) }
		return
	}
	if os.args.len == 5 && os.args[4] == 'conversations' {
		recover_conversations() or { exit(1) }
		return
	}
	if os.args.len != 4 { exit(1) }
	run() or {
		eprintln('Turn restart failed')
		exit(1)
	}
}

fn run() ! {
	host := hashish.VroomTurnHost{
		model: 'demo'
		version: 1
		telemetry: true
		authorize: fn (kind string, name string) bool {
			return (kind == 'model' && name == 'demo') || (kind == 'tool' && name == 'review')
				|| (kind == 'hook' && name == 'afterTools') || (kind == 'telemetry' && name == 'read')
		}
		generate: fn (request json2.Any) !json2.Any {
			messages := request.as_map()['messages']!.as_array()
			if messages.len == 1 {
				mark('model')
				return {'calls':json2.Any([json2.Any({
					'id':json2.Any('one')
					'name':'review'
					'arguments':map[string]json2.Any{}
				})])}
			}
			if messages.len != 3 || messages.last().as_map()['toolCallId']!.str() != 'one' {
				return error('Invalid context')
			}
			mark('answer')
			return {'answer':json2.Any('Reviewed')}
		}
		after_tools: fn (_ json2.Any) !json2.Any {
			mark('decide')
			return {'product':json2.Any('Billing')}
		}
		finish_hook: fn (task json2.Any) !bool {
			if task.as_map()['input']!.as_map()['product']!.str() != 'Billing' {
				return error('Invalid checkpoint')
			}
			mark('finish')
			return false
		}
	}
	tool := hashish.VroomTurnTool{
		name: 'review'
		version: 1
		replay_safe: true
		accept: fn (args json2.Any) bool { return args.as_map().len == 0 }
		execute: fn (_ string,_ json2.Any) !json2.Any {
			mark('tool')
			return {'text':json2.Any('Ready')}
		}
	}
	session := hashish.open_vroom_turns(os.args[1],'review',os.args[2],'demo',host,[tool])!
	defer { session.close() }
	session.submit('release','Review','reject')!
	if os.args[2] == 'create' {
		admission := session.take_telemetry(true)!.as_map()['spans']!.as_array()
		if admission.len != 1 { return error('No admission') }
		println('trace ' + admission[0].as_map()['id']!.str())
	}
	view := session.view()!.as_map()
	println('resume-' + view['sequence']!.i64().str() + '-' + view['phase']!.str())
	for _ in 0 .. 6 {
		step := session.step()!
		if step is json2.Null { break }
		if step.as_map()['phase']!.str() == 'hook' { mark('stored') }
	}
	final := session.view()!.as_map()
	if final['phase']!.str() != 'idle' || final['sequence']!.i64() != 8 { return error('Invalid sequence') }
	message := session.answer('release')!.as_map()['model']!.as_array()[0]
	if message.as_map()['content']!.as_array()[0].as_map()['text']!.str() != 'Reviewed' {
		return error('Wrong answer')
	}
	mark('idle')
	session.close()
	println(json2.encode(session.take_telemetry(true)!))
}
