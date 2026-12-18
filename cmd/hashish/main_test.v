module main

fn test_help_and_version() ! {
	assert run([]string{})! == 0
	assert run(['--help'])! == 0
	assert run(['--version'])! == 0
}

fn test_operator_commands() ! {
	for action in ['check', 'sync', 'pin', 'review'] {
		assert parse([action, '--root', 'examples/dispatch'])!.root.ends_with('dispatch')
	}
	cmd := parse(['rules', '--policy=policy.json', 'inspect', 'result', '--root', 'examples/dispatch'])!
	assert cmd.args == ['inspect', 'result']
	assert cmd.values['policy'] == 'policy.json'
	assert cmd.root.ends_with('dispatch')
	assert parse(['run', '--', '-foo'])!.args == ['-foo']
}

fn test_no_unbrokered_or_catalog_development_commands() {
	for args in [['mcp'], ['search', 'x'], ['get', 'x'], ['neighbors', 'x'], ['github', 'status'],
		['init', 'dir'], ['bootstrap', 'node-cli'], ['decision', 'ADR', 'title']] {
		parse(args) or { continue }
		assert false, 'Unexpected command: ${args}'
	}
}

fn test_invalid_arguments() {
	for args in [['--unknown'], ['rules'], ['rules', 'inspect'], ['rules', 'inspect', 'result',
		'x'], ['rules', 'inspect', 'result', '--policy'], ['check', '--id', 'demo'], ['sync', '-'],
		['activity', '--limit', '2', '--limit=1']] {
		parse(args) or { continue }
		assert false, 'Expected error for ${args}'
	}
	for text in ['-1', '0', '1.5', '2147483648', '2x'] {
		number(text) or { continue }
		assert false, 'Expected error for ${text}'
	}
}

fn test_harness_arguments_do_not_assign_identity_or_approval() ! {
	cmd := parse(['run', 'input.json', '--root', 'catalog', '--policy=reviewed.json'])!
	assert cmd.args == ['input.json']
	assert cmd.values['policy'] == 'reviewed.json'
	for invalid in [['run'], ['run', 'a', '--agent', 'master'], ['skills', '--approve', 'yes'],
		['mcp', '--policy', 'reviewed.json'], ['harness-mcp', '--root', 'x', '--root', 'y']] {
		if _ := parse(invalid) {
			assert false
		}
	}
}

fn test_sign_in_and_audit_flags() ! {
	for action in ['login', 'logout', 'whoami'] {
		assert parse([action, '--root', 'examples/dispatch'])!.command == action
		if _ := parse([action, '--token', 'fake']) {
			assert false
		}
	}
	report := parse(['activity', '--trace', 'abc', '--user', 'anonymous', '--limit=1'])!
	assert number(report.values['limit'])! == 1
	assert report.values['trace'] == 'abc'
	assert report.values['user'] == 'anonymous'
	if _ := parse(['run', 'request.json', '--user', 'anyone']) {
		assert false
	}
}
