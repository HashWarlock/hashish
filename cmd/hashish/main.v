module main

import hashish
import hashish.internal.contracts
import json2
import os
import strconv

const usage = 'Hashish · governed workflows and security rules

Operator commands
  hashish credential <store|erase> <github|mongodb|neo4j|vroom-backup|vroom-radius>
  hashish check
  hashish sync
  hashish pin
  hashish review [--policy harness.json]
  hashish pipeline inventory <portfolio.json> | delivery <inventory.json>
  hashish pipeline run <portfolio.json> | latest | history | show <digest>
  hashish pipeline export <board.html>                Save the latest snapshot
  hashish standards [query]
  hashish rules <workflow> <node> [--stage stage] [--policy harness.json]

User commands
  hashish login | whoami | logout
  hashish skills [--policy harness.json]
  hashish access show [principal] [--policy harness.json]
  hashish access grant <principal> <skill> | revoke <principal> <skill>
  hashish access invite <principal> <role> | accept <id> | withdraw <principal> <id>
  hashish access radius-sync <org> | radius-watch <org> | radius-show <org>
  hashish access radius-grant <org> <group-digest> <role> | radius-revoke <org> <group-digest> <role>
  hashish access radius-disconnect <org>
  hashish run <request.json> [--policy harness.json]
  hashish vroom [--policy harness.json]                Launch Vroom and My Map
  hashish vroom config | apply                     Review plugin policy or reload switches
  hashish vroom start | status | stop | restart       Manage the local background service
  hashish vroom plugin-plan [plan.json]                Preview pinned plugin dependencies offline
  hashish vroom plugin-sources <installation> [follow <review-digest>]
  hashish vroom plugin-scan <folder> [plan.json] [shared-folder]
  hashish vroom plugin-watch <folder> [plan.json] [shared-folder]
  hashish vroom telemetry [before-ms]
  hashish vroom backup <folder|radius> <name>     Encrypt all product Vrooms
  hashish vroom restore <folder|radius> <name>    Restore into a fresh Vroom store
  hashish vroom export <id> <revision>                Write Pi JSONL to stdout
  hashish vroom inspect-export <relative.jsonl>       Verify a Vroom export offline
  hashish vroom inspect-install <name>                Check a stopped Pi Roam installation
  hashish vroom migrate <name> [apply]                Preview or apply a Pi Roam reset migration
  hashish vroom inspect-store <directory>             Check a stopped Pi Durable JSONL store
  hashish vroom recover-store <directory> <new-name>  Recover a separate copy under --root
  hashish vroom task-store <create|read|write> <name> <owner>  Run private keyed tasks
  hashish vroom chord-store <create|read|write|replica|import> <name> <owner>  Open a private Durable store
  hashish vroom sqlite-store <create|read|write> <name.sqlite> [prefix]  Open a local Pi database
  hashish vroom live-store <create|read|write> <name>  Open a persistent local JSONL journal
  hashish vroom memory-store [directory]              Read JSON lines from stdin in a temporary store
  hashish vroom stage-store [directory] <new-name>    Publish a temporary store to a fresh directory
  hashish vroom query-store <directory> <query.json>  Read committed records from a stopped store
  hashish vroom commit-store <directory> <changes.json> <new-name>
                                                      Save all batches in a new store
  hashish vroom list | stats | create <title> | show <id>
  hashish vroom tui [id]                              Browse rooms and messages with the keyboard
  hashish vroom terminal [id]                         Preview rooms or the latest messages
  hashish vroom tools <id>
  hashish vroom search <query> | history <id> <query> [before-revision]
  hashish vroom entries <args.json>                    Page through messages at a fixed revision
  hashish vroom files <id> [revision] | file <id> <stage/name.md> [revision]
  hashish vroom checkout <id> [revision]
  hashish vroom write <args.json> | watch <id> <after>
  hashish vroom follow <id> <after> [once]           Stream revision summaries with reconnect
  hashish vroom link <id> <text|binary>[+deflate]     Follow a room over framed standard I/O
  hashish vroom context <id> <revision> | context <args.json> | run <id> <taskId>
  hashish vroom tasks <id>
  hashish vroom plan-summary <id> <revision> <keep-recent-tokens>
  hashish vroom handoff <args.json>
  hashish vroom generate <args.json> | drain | worker
  hashish vroom supervise [idle-seconds [recover]]    Manage room workers over a local pipe
  hashish vroom worker <id> [idle-seconds]            Run one room with a local control pipe
  hashish map [--policy harness.json]
  hashish harness-mcp [--policy harness.json]
  hashish activity [--user sha256:...] [--trace id] [--limit 50] [--policy harness.json]
  hashish telemetry [--user sha256:...] [--trace id] [--format json|prometheus] [--policy harness.json]

All commands accept --root <product-directory> (default current directory).
Telemetry prints JSON by default. Choose --format prometheus for a text snapshot.
Review mise.toml before pin. Run sync after edits. check exits 1 for gaps or drift.'

struct Arguments {
	command    string
	root       string
	values     map[string]string
	args       []string
	prometheus bool
}

fn parse(args []string) !Arguments {
	if args.len == 0 { return error(usage) }
	command := args[0]
	arity, scope := contracts.cli_command(command)
	if arity < 0 { return error(usage) }
	mut positional := []string{}
	mut options := map[string]string{}
	mut literal := false
	for i := 1; i < args.len; i++ {
		arg := args[i]
		if !literal && arg == '--' {
			literal = true
		} else if !literal && arg.starts_with('-') {
			key := arg.all_before('=')[2..] or { return error('Unknown option: ' + arg) }
			if !contracts.cli_option(scope, key, arg.starts_with('--'), key in options) {
				return error('Unknown or duplicate option: ' + arg)
			}
			if arg.contains('=') {
				options[key] = arg.all_after_first('=')
			} else {
				i++
				if i >= args.len || args[i].starts_with('--') {
					return error('Missing value for ' + arg)
				}
				options[key] = args[i]
			}
			if options[key].trim_space() == '' { return error('Missing value for --' + key) }
		} else {
			if arg.trim_space() == '' { return error(usage) }
			positional << arg
		}
	}
	if command == 'access' {
		action := positional[0] or { '' }
		if !contracts.access_command(action, positional.len) && !contracts.invite_command(action, positional.len)
			&& !contracts.roster_command(action, positional.len) {
			return error(usage)
		}
	} else if command == 'vroom' {
		if !contracts.vroom_command(positional[0] or { '' }, positional.len) { return error(usage) }
		if positional.len > 0 && positional[0] == 'supervise' {
			if contracts.runner_option(positional.len, positional[2] or { '' }) == 0 {
				return error(usage)
			}
			seconds := positional[1] or { '300' }
			if seconds.len == 0 || seconds.len > 5 || !seconds.bytes().all(it.is_digit())
				|| !contracts.worker_idle_seconds(seconds.int()) { return error(usage) }
		}
		if positional.len == 4 && positional[0] == 'follow' && positional[3] != 'once' { return error(usage) }
		// A bare room ID requires its revision. Only a JSON request
		// may supply the room and revision in one argument.
		if positional.len == 2 && positional[0] == 'context' && !positional[1].ends_with('.json') {
			return error(usage)
		}
	} else if command == 'pipeline' {
		if !contracts.pipeline_command(positional[0] or { '' }, positional.len) { return error(usage) }
	} else if command == 'standards' {
		if positional.len > 1 { return error(usage) }
	} else if positional.len != arity { return error(usage) }
	if command == 'credential' && !contracts.credential_command(positional[1], positional[0]) {
		return error(usage)
	}
	valid, prometheus := contracts.cli_format(options['format'] or { 'json' })
	if !valid { return error('Expected --format json or prometheus') }
	return Arguments{
		command:    command
		root:       os.abs_path(options['root'] or { '.' })
		values:     options
		args:       positional
		prometheus: prometheus
	}
}

fn number(text string) !int {
	if text == '' || !text.bytes().all(it.is_digit()) {
		return error('Expected a positive integer: ' + text)
	}
	n := strconv.parse_int(text, 10, 64) or { return error('Expected a positive integer: ' + text) }
	value := contracts.cli_number(n)
	if value == 0 { return error('Expected a positive integer: ' + text) }
	return value
}

fn execute(cmd Arguments) !json2.Any {
	root := cmd.root
	opts := cmd.values.clone()
	first := cmd.args[0] or { '' }
	match cmd.command {
		'credential' { return hashish.credential(root, first, cmd.args[1])! }
		'login', 'whoami', 'logout' { return hashish.authentication(root, cmd.command)! }
		'activity' {
			return hashish.activity(root, opts['policy'], opts['user'], opts['trace'], number(opts['limit'] or { '50' })!)!
		}
		'telemetry' {
			return hashish.telemetry(root, opts['policy'], opts['user'], opts['trace'])!
		}
		'review' { return hashish.review_policy(root, opts['policy'])! }
		'access' { return hashish.manage_access(root, opts['policy'], cmd.args)! }
		'skills' { return hashish.list_skills(root, opts['policy'])! }
		'vroom' { return hashish.vroom(root, opts['policy'], cmd.args)! }
		'run' { return hashish.run_request(root, opts['policy'], first)! }
		'pipeline' { return hashish.pipeline(root, cmd.args)! }
		'standards' { return hashish.standards(first)! }
		'rules' { return hashish.review_stage(root, opts['policy'], first, cmd.args[1], opts['stage'])! }
		'pin' { return hashish.pin(root)! }
		'sync' { return hashish.sync(root)! }
		'check' { return hashish.check(root)! }
		else { return error(usage) }
	}
}

fn run(args []string) !int {
	if args.len == 0 || args[0] in ['-h', '--help', 'help'] {
		println(usage)
		return 0
	}
	if args == ['--version'] {
		println(hashish.version)
		return 0
	}
	cmd := parse(args)!
	if cmd.command == 'map' || (cmd.command == 'vroom' && cmd.args.len == 0) {
		hashish.serve_map(cmd.root, cmd.values['policy'])!
		return 0
	}
	if cmd.command == 'harness-mcp' {
		hashish.serve_harness(cmd.root, cmd.values['policy'])!
		return 0
	}
	if cmd.command == 'vroom' && cmd.args[0] == 'tui' {
		terminal_loop(cmd)!
		return 0
	}
	if cmd.command == 'vroom' && cmd.args[0] == 'follow' {
		$if !windows { os.signal_ignore(.pipe) }
		execute(cmd)!
		return 0
	}
	result := execute(cmd)!
	if cmd.command == 'vroom' && cmd.args[0] == 'chord-store' && cmd.args[1] == 'import' {
		unbuffer_stdout()
		mut out := os.stdout()
		out.write_string(hashish.compact({'result': result}) + '\n') or {
			return error('Cannot write import receipt. Check store status before retrying.')
		}
		return 0
	}
	if cmd.command == 'vroom' && (cmd.args[0] in ['server', 'link', 'supervise', 'memory-store', 'stage-store', 'live-store', 'sqlite-store', 'chord-store', 'task-store'] || (cmd.args[0] == 'worker' && cmd.args.len > 1)) { return 0 }
	if cmd.command == 'vroom' && cmd.args[0] == 'query-store' {
		// Results may include deeply nested records. Avoid indent amplification
		// and check even a short write to a redirected output device.
		unbuffer_stdout()
		mut out := os.stdout()
		out.write_string(hashish.compact(result) + '\n') or { return error('Cannot write Durable query result') }
		return 0
	}
	if cmd.command == 'vroom' && cmd.args[0] == 'export' {
		raw := result.as_map()['jsonl'] or { return error('Transcript unavailable') }
		if raw !is string { return error('Transcript unavailable') }
		// Report a full output device during the checked write, even for a short header.
		unbuffer_stdout()
		mut out := os.stdout()
		out.write_string(raw) or { return error('Cannot write transcript') }
		return 0
	}
	if cmd.command == 'vroom' && cmd.args[0] == 'terminal' {
		mode := os.getenv('TERM')
		color := mode !in ['', 'dumb'] && os.getenv('NO_COLOR') == '' && os.is_atty(1) > 0
		print(hashish.terminal_view(result, color, os.getenv('COLORTERM') in ['truecolor', '24bit'])!)
		return 0
	}
	if cmd.prometheus {
		print(hashish.prometheus(result)!)
	} else {
		print(hashish.pretty(result))
	}
	if cmd.command == 'pipeline' {
		return contracts.pipeline_status(cmd.args[0], (result.as_map()['ready'] or { json2.Any(true) }).bool())
	}
	if cmd.command == 'vroom' && cmd.args[0] in ['plugin-plan', 'plugin-scan', 'plugin-sources']
		&& result.as_map()['status']!.str() in ['refused', 'needsCompanions'] { return 2 }
	if cmd.command == 'vroom' && cmd.args[0] == 'inspect-store'
		&& result.as_map()['needsRecovery']! == json2.Any(true) { return 2 }
	if cmd.command == 'vroom' && cmd.args[0] == 'inspect-export'
		&& result.as_map()['complete']! != json2.Any(true) { return 2 }
	if cmd.command == 'vroom' && cmd.args[0] == 'apply' && result.as_map()['stopped']! is string { return 1 }
	if cmd.command == 'vroom' && cmd.args[0] == 'status' && result.as_map()['state']!.str() != 'running' { return 1 }
	if cmd.command == 'check' && !result.as_map()['ok']!.bool() { return 1 }
	return 0
}

fn main() {
	rex := rex_enabled(os.args[1] or { '' })
	if rex { eprint(rex_status(true, 'working')) }
	status := run(os.args[1..]) or {
		if rex { eprint(rex_status(true, 'error')) }
		eprintln('hashish: ' + err.msg())
		exit(1)
	}
	if rex { eprint(rex_status(true, if status == 0 { 'done' } else { 'error' })) }
	if status != 0 { exit(status) }
}
