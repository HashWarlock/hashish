module engine

import os
import time

fn test_room_worker_idle_budget_is_positive_decimal_seconds() ! {
	assert worker_interval('1')! == 1000
	assert worker_interval('300')! == 300000
	assert worker_interval('86400')! == 86400000
	for raw in ['', '0', '-1', ' 5', '1.5', '1s', '86401', '4294967297'] {
		if _ := worker_interval(raw) {
			assert false, raw
		}
	}
}

fn test_worker_command_does_not_grant_any_authority_or_run_scripts() ! {
	assert worker_command('{"chord.workers": {"kind":"shutdown"}}\r')! == .shutdown
	assert worker_command('{"chord.workers":{"scripts":[], "kind":"reload"}}')! == .reload
	for raw in ['', 'null', '{}', '[]', '{"kind":"shutdown"}', '{"chord.workers":null}',
		'{"chord.workers":{"kind":"start"}}', '{"chord.workers":{"kind":"ready"}}',
		'{"chord.workers":{"kind":"shutdown","actor":"someone"}}',
		'{"chord.workers":{"kind":"shutdown"},"product":"other"}',
		'{"chord.workers":{"kind":"start","kind":"shutdown"}}',
		'{"chord.workers":{"kind":"reload","scripts":[],"scripts":[]}}',
		'{"chord.workers":{"kind":"reload","scripts":{}}}',
		'{"chord.workers":{"kind":"reload","scripts":["source"]}}',
		'{"chord.workers":{"kind":"reload","scripts":null}}',
		'{"chord.workers":{"kind":"shutdown"}}' + ' '.repeat(1024)] {
		if _ := worker_command(raw) {
			assert false, raw
		}
	}
}

// Use the real OS pipe on every target. A split read may produce one or
// several chunks. Never wait for EOF after a complete shutdown.
fn testsuite_begin() {
	if os.args.len != 2 || os.args[1] != '--vroom-worker-pipe' { return }
	mut input := WorkerInput{}
	mut count := 0
	for {
		command := input.next() or { exit(2) }
		if command == .wait { continue }
		if command == .shutdown { exit(if count == 1 { 0 } else { 3 }) }
		count++
	}
}

fn test_room_worker_accepts_coalesced_and_split_pipe_frames() {
	mut child := os.new_process(os.executable())
	child.set_args(['--vroom-worker-pipe'])
	child.set_redirect_stdio()
	child.run()
	defer { child.close() }
	assert child.pid > 0
	child.stdin_write('{"chord.workers":{"kind":"re')
	time.sleep(30 * time.millisecond)
	child.stdin_write('load","scripts":[]}}\r\n{"chord.workers":{"kind":"shutdown"}}\n')
	timer := time.new_stopwatch()
	for child.is_alive() {
		if timer.elapsed() > 15 * time.second {
			child.signal_kill()
			child.wait()
			assert false, 'Worker control pipe blocked'
		}
		time.sleep(5 * time.millisecond)
	}
	child.wait()
	assert child.code == 0
}
