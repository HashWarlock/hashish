module roomplugins

import hashish.internal.model
import json2
import os
import rand

// Test-only runtime transport. A fresh process gets its own lease. The
// host retains the same product and session across process replacement.
fn tool_fixture_wire(op string, payload string, request string) !string {
	println(model.encode({
		'base':    json2.Any(op)
		'args':    source_body(payload)!
		'request': request
	}))
	flush_stdout()
	response := os.get_raw_line().trim_space()
	if response == '' || response == 'null' { return error(agent_control_denied) }
	return response
}

fn tool_fixture_call(root string, args json2.Any) !string {
	request := source_text(args, 'request')
	if source_flag(args, 'render') {
		value := json2.decode[ControlResult](model.encode(source_value(args, 'result')),
			strict: true
		)!
		return model.encode(control_activity('activity', source_text(args, 'tool'), value)!)
	}
	if source_flag(args, 'owner') {
		panel := owner_panel(root, model.sha('owner'), fn () i64 { return 1 },
			fn (op string, text string, _ i64) !string {
				if op == 'recordBases' { return '{}' }
				return tool_fixture_wire(op, text, 'owner')!
			})!
		defer { panel.close() }
		person := panel.hold('person', model.sha('owner'))!
		return person.call(source_text(args, 'command'), model.encode(source_value(args, 'args')))!
	}
	lease := source_value(args, 'lease').i64()
	started := source_value(args, 'started').i64()
	worker := ControlWorker{'checkout', 'demo', model.sha('session'), lease, started}
	work := source_flag(args, 'work')
	now := source_value(args, 'now').i64()
	agent := agent_control(root, worker, ControlRuntime{
		workspace: root
		clock:     fn [now] () i64 { return now }
		authorize: fn [work, lease] (check ControlCheck) ControlGrant {
			return ControlGrant{'worker', 'demo', model.sha('session'), lease, 1, work, true, true, check.conversation == 'main'}
		}
		base:      fn (call ControlInvocation) !string {
			assert call.generation == 1
			return tool_fixture_wire(call.operation, call.payload, call.receipt)!
		}
		review:    fn [root] (name string, _ string) !SourceReview {
			for dir, expected in {
				'agents-plugin': 'ana.agents'
				'code/made':     'ana.made'
			} {
				if name != 'dir:' + os.join_path(root, dir) { continue }
				data := source_file(root, dir + '/plugin.json', plugin_file_bytes)!
				if read_manifest(data, false).name != expected { return error(source_invalid) }
				return SourceReview{dir, model.sha(data), '', false}
			}
			return error(source_invalid)
		}
	})!
	value := agent.call(source_text(args, 'conversation'), request, source_text(args, 'tool'),
		model.encode(source_value(args, 'args')))!
	return json2.encode(value)
}

fn test_worker_tool_bridge() ! {
	if os.getenv('HASHISH_AGENT_CONTROL_TEST') != '1' {
		root := os.join_path(os.temp_dir(), 'agent-call-' + rand.uuid_v4())
		os.mkdir(root, mode: 0o700)!
		defer { os.rmdir_all(root) or {} }
		if _ := tool_fixture_call(root, source_body('{"tool":"pi__control__plugins__config","work":false,"request":"q","lease":1,"started":100,"now":200,"conversation":"main","args":{}}')!) {
			assert false
		} else {
			assert err.msg() == agent_control_work
		}
		return
	}
	root := os.getenv('HASHISH_AGENT_CONTROL_ROOT')
	println('{"ready":true}')
	flush_stdout()
	for {
		line := os.get_raw_line()
		if line.len == 0 { break }
		answer := tool_fixture_call(root, source_body(line.trim_space())!) or {
			println(model.encode({
				'error': json2.Any(err.msg())
			}))
			flush_stdout()
			continue
		}
		println('{"reply":' + answer + '}')
		flush_stdout()
	}
}
