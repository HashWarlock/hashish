module roomplugins

import hashish.internal.model
import json2
import os
import rand

@[heap]
struct AgentAccessDemo {
	root string
mut:
	block      string
	generation i64 = 6
	operations []string
}

fn (mut demo AgentAccessDemo) bind() !AgentControl {
	return agent_control(demo.root, ControlWorker{'billing', 's', model.sha('worker'), 7, 10}, ControlRuntime{
		clock:     fn () i64 { return 200 }
		authorize: fn [demo] (_ ControlCheck) ControlGrant {
			return ControlGrant{
				kind:       if demo.block == 'person' { 'person' } else { 'worker' }
				session:    if demo.block == 'other' { 'b' } else { 's' }
				principal:  model.sha(if demo.block == 'subject' { 'guest' } else { 'worker' })
				lease:      if demo.block == 'lease' { 8 } else { 7 }
				generation: demo.generation
				approved:   demo.block != 'broker'
				enabled:    demo.block != 'disabled'
				work:       demo.block != 'work'
				primary:    demo.block != 'subagent'
			}
		}
		base:      fn [mut demo] (q ControlInvocation) !string {
			demo.operations << q.operation
			if demo.block == 'revoke' { demo.generation++ }
			if q.operation == 'config' {
				return '{"checked":true,"files":[{"name":"mcp.json","layers":[{"layer":"pi","leaves":[{"at":"/mcpServers/web","value":{"token":"sensitive"}}]}],"entries":[{"at":"/mcpServers/web","status":"held","text":"sensitive"}]}]}'
			}
			if q.operation == 'snapshot' {
				return '{"revision":1,"supervised":false,"discovery":{"plugins":[]}}'
			}
			if q.operation == 'apply' {
				if demo.block == 'loss' { return error('private reason') }
				return '{"kind":"released"}'
			}
			return error('unexpected')
		}
	})!
}

fn test_worker_bindings_and_all_device_checks_precede_any_effect() ! {
	root := os.join_path(os.temp_dir(), 'agent-scope-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut d := &AgentAccessDemo{ root: root }
	agent := d.bind()!
	for reason in ['person', 'other', 'subject', 'lease', 'broker', 'disabled', 'work'] {
		d.block = reason
		for tool in control_tool_names() {
			if _ := agent.call('main', 'case', tool, '{}') {
				assert false
			} else {
				assert err.msg() == if reason == 'work' {
					agent_control_work
				} else {
					agent_control_denied
				}
			}
		}
	}
	d.block = 'subagent'
	if _ := agent.call('task', 'case', control_prefix + 'restart', '{}') {
		assert false
	} else {
		assert err.msg() == agent_control_scope
	}
	d.block = ''
	for tool, args in {
		'config':  '{"check":true,"check":false}'
		'apply':   '{"lease":7}'
		'switch':  '{"plugins":["x"],"on":false,"revision":1}'
		'list':    '{"person":"owner"}'
		'errors':  '{"plugin":"../../x"}'
		'new':     '{"name":"team.review","description":"x","folder":"~/x","workspace":"/"}'
		'sources': '{"base":"home"}'
		'update':  '{"source":"https://user:password@example.invalid/plugins"}'
		'install': '{"source":"./docs","approval":true}'
		'missing': '{}'
	} {
		if _ := agent.call('main', 'bad', control_prefix + tool, args) {
			assert false, tool
		}
	}
	assert d.operations.len == 0 && !os.exists(os.join_path(root, agent_receipt_file))
	d.block = 'revoke'
	if _ := agent.call('main', 'read', control_prefix + 'config', '{}') {
		assert false
	}
	d.block = ''
	value := agent.call('main', 'read', control_prefix + 'config', '{}')!
	assert value.body.contains('"checked":false') && value.body.contains('"present":true')
	assert !value.body.contains('sensitive') && !value.lines.join(' ').contains('sensitive')
}

fn test_released_apply_and_lost_transport_are_distinct_and_never_reexecuted() ! {
	root := os.join_path(os.temp_dir(), 'agent-object-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut d := &AgentAccessDemo{ root: root }
	agent := d.bind()!
	first := agent.call('main', 'a', control_prefix + 'apply', '{}')!
	assert first.status == 'ok' && first.body == '{"kind":"replaced"}'
	d.block = 'loss'
	fail := agent.call('main', 'b', control_prefix + 'apply', '{}')!
	assert fail.status == 'interrupted' && fail.body == '{}' && !fail.lines.join(' ').contains('private')
	d.block = ''
	fresh := d.bind()!
	assert fresh.call('main', 'a', control_prefix + 'apply', '{}')! == first
	assert fresh.call('main', 'b', control_prefix + 'apply', '{}')! == fail
	assert d.operations == ['snapshot', 'apply', 'snapshot', 'apply']
}

fn test_tool_error_limit_and_lock_projection() ! {
	mut entries := []json2.Any{}
	for i in 0 .. 22 {
		entries << json2.Any({
			'plugin':  json2.Any('foo')
			'last':    i + 1
			'message': 'failure ' + i.str()
			'extra':   'private'
		})
	}
	value := control_pages(json2.Any({
		'errors':  json2.Any(entries)
		'dropped': 1
	}), {
		'foo': 'app.one'
	}, 'app.one')!
	doc := source_body(value.body)!
	shown := source_list(doc, 'errors')
	assert shown.len == 20 && source_value(doc, 'dropped').int() == 3
	assert source_text(shown[0], 'message') == 'failure 21'
	assert source_text(shown.last(), 'message') == 'failure 2'
	assert !value.body.contains('private')
	for name in ['pi.json', 'custom.json'] {
		checked := control_config(source_body('{"checked":true,"files":[{"name":"${name}","layers":[{"layer":"pi","leaves":[{"at":"/kinds/a/lock","value":false},{"at":"/kinds/b/lock","value":"hidden"},{"at":"/kinds/c/value","value":true}]}]}]}')!, true)!
		assert checked.body.contains('"value":false') == (name == 'pi.json')
		assert !checked.body.contains('hidden') && !checked.body.contains('"value":true')
	}
}
