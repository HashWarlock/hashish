module main

fn test_help_and_version() ! {
	assert run([]string{})! == 0
	assert run(['--help'])! == 0
	assert run(['--version'])! == 0
}

fn test_credential_commands_never_accept_a_secret_or_custom_account() ! {
	for service in ['github', 'mongodb', 'neo4j', 'vroom-backup', 'vroom-radius'] {
		for action in ['store', 'erase'] {
			assert parse(['credential', action, service])!.args == [action, service]
		}
	}
	for args in [['credential', 'store'], ['credential', 'erase', 'session-v1'],
		['credential', 'get', 'github'], ['credential', 'store', 'mongodb', 'token'],
		['credential', 'store', 'neo4j', '--policy=other']] {
		parse(args) or { continue }
		assert false
	}
}

fn test_operator_commands() ! {
	for action in ['check', 'sync', 'pin', 'review', 'map'] {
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

fn test_cli_command_option_scopes_and_limit_boundaries() ! {
	assert number('0001')! == 1
	assert number('2147483647')! == 2147483647
	for invalid in ['', '9223372036854775807', '9223372036854775808', '000', '1_0', '+2'] {
		if _ := number(invalid) {
			assert false, 'Unexpected number: ' + invalid
		}
	}
	for invalid in [['check', '--policy=x'], ['login', '--policy=x'], ['skills', '--limit=5'],
		['harness-mcp', '--trace=x'], ['activity', '--approve=x'], ['activity', '--agent=x'],
		['review', '-xroot=other'], ['rules', 'a', 'b', '--policy=x', '--policy', 'y']] {
		if _ := parse(invalid) {
			assert false, 'Unexpected arguments: ${invalid}'
		}
	}
}

fn test_telemetry_scopes_and_formats() ! {
	assert !parse(['telemetry'])!.prometheus
	assert !parse(['telemetry', '--format=json'])!.prometheus
	cmd := parse(['telemetry', '--trace', 'abc', '--user=anonymous', '--policy', 'harness.json',
		'--format', 'prometheus', '--root=examples/dispatch'])!
	assert cmd.prometheus
	assert cmd.root.ends_with('dispatch')
	assert cmd.values['policy'] == 'harness.json'
	assert cmd.values['trace'] == 'abc'
	assert cmd.values['user'] == 'anonymous'
	for invalid in [['telemetry', 'extra'], ['telemetry', '--limit=10'], ['telemetry', '--token=x'],
		['telemetry', '--format='], ['telemetry', '--format=json', '--format=prometheus'],
		['telemetry', '--format', 'csv'], ['telemetry', '--format', 'Prometheus'],
		['activity', '--format=prometheus'], ['harness-mcp', '--format=prometheus']] {
		if _ := parse(invalid) {
			assert false, 'Unexpected arguments: ${invalid}'
		}
	}
}

fn test_supervisor_recovery_requires_a_valid_interval_and_the_exact_mode() ! {
	for seconds in ['1', '60', '300', '86400'] {
		args := ['vroom', 'supervise', seconds, 'recover']
		assert parse(args)!.args == args[1..]
	}
	for interval in ['one', '0', '1.5', '-1', '86401', '000001', '4294967297', 'recover'] {
		if _ := parse(['vroom','supervise',interval]) { assert false, interval }
		if _ := parse(['vroom','supervise',interval,'recover']) { assert false, interval }
	}
	for mode in ['two', 'auto', 'Recover', 'recover ', '60'] {
		if _ := parse(['vroom','supervise','60',mode]) { assert false, mode }
	}
	if _ := parse(['vroom','supervise','60','recover','recover']) { assert false }
}

fn test_vroom_subcommands_reject_ambiguous_arguments() ! {
	for args in [['vroom'], ['vroom','backup','/private','first'], ['vroom','restore','/private','first'],
		['vroom','export','id','4'], ['vroom','inspect-store','a'], ['vroom','recover-store','a','b'], ['vroom','query-store','a','request.json'],
		['vroom','commit-store','a','request.json','out'], ['vroom','memory-store'], ['vroom','memory-store','a'],
		['vroom','chord-store','replica','example','harness'],
		['vroom','chord-store','import','example','harness'],
		['vroom','task-store','write','example','harness'],
		['vroom','sqlite-store','read','test.sqlite'], ['vroom','sqlite-store','create','test.sqlite','p_'],
		['vroom','live-store','read','journal'], ['vroom','stage-store','out'], ['vroom','stage-store','a','out'],
		['vroom','inspect-export','main.jsonl'], ['vroom','telemetry'], ['vroom','telemetry','10000'], ['vroom', 'plugin-plan'], ['vroom', 'plugin-plan', 'plan.json'],
		['vroom', 'plugin-sources', 'local'], ['vroom', 'plugin-sources', 'local', 'follow', 'review'],
		['vroom', 'plugin-scan', 'local'], ['vroom', 'plugin-scan', 'local', 'plan.json'],
		['vroom', 'plugin-watch', 'local', 'plan.json', 'shared'],
		['vroom', 'list'], ['vroom', 'drain'], ['vroom', 'worker'], ['vroom', 'worker', 'id'], ['vroom', 'worker', 'id', '10'],
		['vroom', 'supervise'], ['vroom', 'supervise', '1'], ['vroom', 'terminal'], ['vroom', 'terminal', 'id'],
		['vroom', 'tui'], ['vroom', 'tui', 'id'], ['vroom','tasks','id'], ['vroom','plan-summary','id','5','128'],
		['vroom', 'generate', 'turn.json'], ['vroom', 'create', 'Delivery'],
		['vroom', 'follow', 'id', '0'], ['vroom', 'follow', 'id', '16', 'once'],
		['vroom', 'show', 'id'], ['vroom', 'write', 'input.json'], ['vroom', 'context', 'id', '1'],
		['vroom', 'context', 'preview.json'], ['vroom', 'context', 'inputs/preview.json', '--policy', 'test.json'],
		['vroom', 'watch', 'id', '0'], ['vroom', 'link', 'id', 'text'], ['vroom', 'link', 'id', 'binary'], ['vroom', 'run', 'id', 'task', '--policy', 'test.json']] {
		assert parse(args)!.command == 'vroom'
	}
	for args in [['vroom','export','id'], ['vroom','export','id',''], ['vroom','export','id','-1'],
		['vroom','export','id','2','extra'],
		['vroom','stage-store'], ['vroom','stage-store','a','b','c'], ['vroom','stage-store','a',''],
		['vroom','task-store','write','example'],
		['vroom','chord-store','replica','example'], ['vroom','chord-store','read','example','owner','extra'],
		['vroom','sqlite-store','read'], ['vroom','sqlite-store','read','test.sqlite','p_','extra'],
		['vroom','live-store','read'], ['vroom','live-store','read','a','b'], ['vroom','memory-store','a','b'], ['vroom','memory-store',''],
		['vroom','inspect-store'], ['vroom','inspect-store','a','b'],
		['vroom','commit-store','a','request.json'], ['vroom','commit-store','a','r','b','extra'],
		['vroom','query-store'], ['vroom','query-store','a'], ['vroom','query-store','a','b','c'],
		['vroom','backup'], ['vroom','restore','/private'], ['vroom','backup','/private','one','secret'],
		['vroom','restore','/private','one','replace'],
		['vroom','recover-store'], ['vroom','recover-store','a'], ['vroom','recover-store','a','b','c'],
		['vroom','inspect-export'], ['vroom','inspect-export','x','y'], ['vroom','telemetry','10000','other'], ['vroom', 'plugin-plan', 'plan.json', 'other'],
		['vroom','tasks'], ['vroom','tasks','id','1'], ['vroom','plan-summary','id','5'], ['vroom','plan-summary','id','5','128','extra'],
		['vroom', 'plugin-sources'], ['vroom', 'plugin-sources', 'local', 'follow'],
		['vroom', 'plugin-watch'], ['vroom', 'plugin-scan'], ['vroom', 'plugin-watch', 'a', 'b', 'c', 'd'], ['vroom', 'write'], ['vroom', 'generate'], ['vroom', 'drain', 'other'], ['vroom', 'worker', 'id', '3', 'extra'],
		['vroom', 'supervise', 'one', 'two'], ['vroom', 'terminal', 'one', 'two'], ['vroom', 'tui', 'a', 'b'], ['vroom', 'context', 'id'], ['vroom', 'unknown'],
		['vroom', 'context', 'preview.jsonl'], ['vroom', 'context', 'preview.json.bak'],
		['vroom', 'context', 'id', '--policy', 'test.json'], ['vroom', 'watch', 'preview.json'],
		['vroom', 'link', 'id'], ['vroom', 'link', 'id', 'text', 'other'],
		['vroom', 'follow', 'id'], ['vroom', 'follow', 'id', '0', 'other'],
		['vroom', 'follow', 'id', '0', 'once', 'extra'],
		['vroom', 'show', 'id', 'other'], ['vroom', 'list', '--user', 'x']] {
		if _ := parse(args) { assert false, 'Unexpected arguments: ${args}' }
	}
}

fn test_offline_transcript_inspection_and_export_require_exact_arguments() ! {
	for args in [['vroom', 'inspect-export', '../room.jsonl'], ['vroom', 'inspect-export', 'file.jsonl', '--policy', 'test.json']] {
		if _ := execute(parse(args)!) {
			assert false
		}
	}
	for rev in ['0', '1.0', '1e1', ' 1', '2147483648', '10000000000'] {
		if _ := execute(parse(['vroom', 'export', 'id', rev])!) {
			assert false
		} else {
			assert err.msg() == 'Expected a positive Vroom revision'
		}
	}
}

fn test_access_operation_is_closed_and_cannot_claim_an_owner() ! {
	for args in [['access', 'show'], ['access', 'show', 'subject'],
		['access', 'grant', 'subject', 'find'],
		['access', 'invite', 'subject', 'viewer'], ['access', 'accept', 'id'],
		['access', 'withdraw', 'subject', 'id'],
		['access','radius-sync','org'], ['access','radius-show','org'], ['access','radius-watch','org'],
		['access','radius-grant','org','group','role'], ['access','radius-revoke','org','group','role'],
		['access','radius-disconnect','org'],
		['access', 'revoke', 'subject', 'find', '--policy', 'policy.json']] {
		assert parse(args)!.command == 'access'
	}
	for args in [['access'], ['access', 'owner'], ['access', 'show', 'user', 'other'],
		['access', 'grant', 'user'], ['access', 'show', '--user=user'],
		['access', 'invite', 'user'], ['access', 'invite', 'user', 'viewer', 'agent'],
		['access', 'accept', 'user', 'id'], ['access', 'accept', 'id', '--owner=me'],
		['access', 'withdraw', 'id'],
		['access','radius-sync','org','token'], ['access','radius-watch'], ['access','radius-show','org','user'],
		['access','radius-grant','org','team'], ['access','radius-revoke','org','group','role','owner'],
		['access', 'grant', 'user', 'skill', '--owner=me'], ['access', 'revoke', 'user', 'find',
			'extra']] {
		if _ := parse(args) {
			assert false
		}
	}
}

fn test_vroom_service_commands_do_not_take_a_pid_or_address() ! {
	for action in ['start', 'status', 'stop', 'restart', 'server', 'config', 'apply'] {
		assert parse(['vroom', action])!.args == [action]
		for extra in ['1', 'other', '--host=0.0.0.0', '--port=4000'] {
			if _ := parse(['vroom', action, extra]) { assert false }
		}
	}
}
