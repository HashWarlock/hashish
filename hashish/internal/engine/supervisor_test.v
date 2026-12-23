module engine

import hashish.internal.chord
import hashish.internal.model { encode }
import json2
import os

const supervisor_a = 'fe58ed87-64e9-4844-a777-1f4c10be23d3'

fn test_supervisor_control_has_no_launch_or_authority_overrides() ! {
	for kind in ['hold', 'release', 'stop', 'retry', 'status'] {
		assert supervisor_command('{"kind":"${kind}","id":"${supervisor_a}"}\r')! == SupervisorRequest{kind, supervisor_a}
	}
	assert supervisor_command('{"kind":"shutdown"}')!.kind == 'shutdown'
	for bad in ['', 'false', '[]', '{}', '{"kind":"hold"}', '{"kind":"start","id":"${supervisor_a}"}',
		'{"kind":"hold","id":"../../x"}', '{"kind":"shutdown","id":"${supervisor_a}"}',
		'{"kind":"hold","kind":"shutdown"}',
		'{"kind":"hold","id":"${supervisor_a}","id":"${supervisor_a}"}',
		'{"kind":"hold","id":"${supervisor_a}","user":"another"}',
		'{"kind":"hold","id":"${supervisor_a}","args":["--root","other"]}',
		'{"kind":"hold","id":"${supervisor_a}","path":"worker.exe"}',
		'{"kind":"hold","id":"${supervisor_a}","scripts":[]}',
		'{"kind":"hold","id":"${supervisor_a}","actor":"mapper"}',
		'{"kind":"shutdown"}' + ' '.repeat(512)] {
		if _ := supervisor_command(bad) {
			assert false, bad
		}
	}
}

fn test_supervisor_binding_pins_every_address_field_and_limits_child_environment() ! {
	source := MapSource{
		root:    'product root'
		product: 'dispatch'
		host:    Host{ path: 'reviewed policy.json', actor: 'mapper', user: 'user1', approval: 'digest', publish: 'never' }
	}
	args := supervisor_args(source, supervisor_a)
	assert args == ['vroom', 'worker', supervisor_a, '--root=product root',
		'--policy=reviewed policy.json']
	binding := supervisor_binding(source, supervisor_a)
	assert binding.starts_with('sha256:') && binding.len == 71
	assert binding != supervisor_binding(source, 'other')
	assert binding != supervisor_binding(MapSource{ ...source, product: 'other' }, supervisor_a)
	for host in [Host{ ...source.host, actor: 'other' }, Host{ ...source.host, user: 'other' },
		Host{ ...source.host, approval: 'other' }] {
		assert binding != supervisor_binding(MapSource{ ...source, host: host }, supervisor_a)
	}
	os.setenv('HASHISH_SUPERVISOR_UNRELATED', 'local-only', true)
	defer { os.unsetenv('HASHISH_SUPERVISOR_UNRELATED') }
	env := supervisor_env(source, supervisor_a)
	assert env['HASHISH_ROOM_BINDING'] == binding
	assert env['HASHSTACK_AGENT'] == 'mapper' && env['HASHSTACK_POLICY_SHA256'] == 'digest'
	for key in ['HASHSTACK_PUBLISH_SHA256', 'HASHISH_SUPERVISOR_UNRELATED', 'OPENAI_API_KEY', 'GH_TOKEN',
		'HASHISH_MAP_PORTFOLIO', 'LD_PRELOAD', 'DYLD_INSERT_LIBRARIES'] {
		assert key !in env
	}
}

fn test_supervisor_report_stream_preserves_split_busy_and_idle_events() ! {
	mut output := ChildOutput{}
	ready := encode(chord.envelope(json2.Any({
		'kind':   json2.Any('ready')
		'runs':   json2.Any(map[string]json2.Any{})
		'idle':   true
		'report': chord.crossed_report(chord.WorkerReport{})!
	})))
	assert output.receive('{"chord.wor')!.len == 0
	assert output.receive('kers":{"kind":"started"}}\r\n' + ready[..7])! == [ChildReport{.started, false}]
	busy := '{"chord.workers":{"kind":"idle","idle":false}}\n'
	idle := '{"chord.workers":{"kind":"idle","idle":true}}\r\n'
	events := output.receive(ready[7..] + '\n' + busy + idle)!
	assert events == [ChildReport{.ready, true}, ChildReport{.idle, false}, ChildReport{.idle, true}]
	assert output.buffer == ''
	for bad in [busy.repeat(17), ' '.repeat(2050), '[]\n', '{"kind":"started"}\n',
		'{"chord.workers":{"kind":"started","data":"unexpected"}}\n',
		'{"chord.workers":{"kind":"idle","idle":1}}\n',
		'{"chord.workers":{"kind":"ready","idle":false}}\n', '{"chord.workers":{"kind":"shutdown"}}\n'] {
		mut reader := ChildOutput{}
		if _ := reader.receive(bad) {
			assert false
		}
	}
}

fn test_supervisor_public_state_exposes_only_route_metadata() {
	view := chord.WorkerView{ generation: 42, holds: 2, status: .running, idle: true }
	state := supervisor_state(supervisor_a, view).as_map()
	assert state.len == 6 && state['status']!.str() == 'running'
	assert state['id']!.str() == supervisor_a && state['holds']!.int() == 2
	assert state['generation']!.int() == 42 && state['idle']!.bool()
	assert state['kind']!.str() == 'state'
	assert supervisor_state(supervisor_a, chord.WorkerView{}).as_map()['status']!.str() == 'stopped'
}
