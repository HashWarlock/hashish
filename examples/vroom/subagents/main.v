module main

// Offline example. A parent delegates an inspection, restarts, and
// consumes the single report. Only the parent can approve a release.
import hashish
import json2
import os
import rand

fn grant(check hashish.VroomSubagentCheck) hashish.VroomSubagentGrant {
	approved := match check.action {
		'session' { check.target == 'review' }
		'tool' { check.target in ['inspect', 'codemode'] }
		'spawn', 'result', 'step', 'model', 'tools', 'report', 'reports', 'ack' { true }
		else { false }
	}
	return hashish.VroomSubagentGrant{
		member:     check.principal == 'sha256:' + 'a'.repeat(64) && check.product == 'billing'
			&& check.room == '00000000-0000-0000-0000-000000000031'
		approved:   approved
		live:       true
		active:     true
		use:        true
		enabled:    true
		generation: 1
		expires_ms: 4102444800000
	}
}

fn generate(agent hashish.VroomSubagentAddress, input json2.Any) !json2.Any {
	messages := input.as_map()['messages']!.as_array()
	tools := input.as_map()['tools']!.as_array().map(it.str())
	if agent.name != 'reviewer' || agent.model != 'local' || tools != ['inspect', 'codemode'] {
		return error('Unexpected assignment')
	}
	if messages.len == 1 {
		return {
			'calls': json2.Any([json2.Any({
				'id':        json2.Any('check')
				'name':      'inspect'
				'arguments': map[string]json2.Any{}
			})])
		}
	}
	if messages.len != 3 || messages[2].as_map()['toolName']!.str() != 'inspect'
		|| messages[2].as_map()['content']!.as_array()[0].as_map()['text']!.str() != '0 critical findings' {
		return error('Missing evidence')
	}
	return {
		'answer': json2.Any('No critical findings. Ready for owner review.')
	}
}

fn main() {
	run() or { panic(err) }
}

fn run() ! {
	root := os.join_path(os.temp_dir(), 'vroom-agent-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	host := hashish.VroomSubagentHost{
		principal: 'sha256:' + 'a'.repeat(64)
		product:   'billing'
		room:      '00000000-0000-0000-0000-000000000031'
		models:    ['local']
		version:   1
		authorize: grant
		generate:  generate
	}
	inspect := hashish.VroomSubagentTool{
		name:        'inspect'
		version:     1
		replay_safe: true
		accept:      fn (args json2.Any) bool { return args.as_map().len == 0 }
		execute:     fn (_ hashish.VroomSubagentAddress, _ string, _ json2.Any) !string {
			return '0 critical findings'
		}
	}
	tools := [inspect, hashish.VroomSubagentTool{ ...inspect, name: 'release', main_only: true }]
	session := hashish.open_vroom_subagents(root, 'review', 'create', 'billing', host, tools)!
	defer { session.close() }
	child := session.spawn_child('audit', hashish.VroomSubagentOptions{
		name:  'reviewer'
		task:  'Check the Billing release'
		tools: ['inspect', 'release']
	})!
	if 'release' in child.tools || 'inspect' !in child.tools { return error('Unexpected grant') }
	println('Billing  |  Reviewer can inspect. Release stays with the owner.')
	session.step(child.agent.id)!
	session.close()
	reopened := hashish.open_vroom_subagents(root, 'review', 'write', 'billing', host, tools)!
	defer { reopened.close() }
	decision := reopened.run('audit', 2)!
	if decision.state != 'idle' { return error('Incomplete review') }
	println('Review   |  ' + decision.text)
	reports := reopened.pending()!
	if reports.len != 1 || reports[0].text != decision.text { return error('Missing report') }
	reopened.acknowledge(reports[0].key)!
	if reopened.pending()!.len != 0 { return error('Duplicate report') }
	println('Billing  |  One report received after restart.')
}
