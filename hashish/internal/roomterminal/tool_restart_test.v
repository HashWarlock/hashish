module roomterminal

import hashish.internal.model
import os
import rand

// Exercise a separate worker heap and SQLite connection. The device's
// receipt is outside the database. It contains only the attempt ID.
fn interrupt_store(root string) !TerminalStore {
	return store_with_clock(TerminalScope{root, 'catalog', '11111111-1111-4111-8111-111111111111', model.sha('worker')}, fn (_ TerminalCheck) TerminalApproval {
		return TerminalApproval{
			own_worker: true
			live:       true
			permit:     true
			work:       true
			located:    true
			epoch:      1
			expires_ms: 101000
		}
	}, fn () i64 { return 100000 })!
}

fn interrupted_send() TerminalCall {
	return TerminalCall{ task: 'send-once', kind: 'send', number: 1, input: 'x'.bytes() }
}

fn run_terminal_worker(root string, phase string) int {
	mut child := os.new_process(os.executable())
	defer { child.close() }
	child.set_work_folder(root)
	child.set_args(['--interrupt-vroom-terminal', phase])
	child.wait()
	return child.code
}

fn no_terminal_effect(_ TerminalEffect) !TerminalOutcome {
	return error('unexpected dispatch')
}

fn device_echo(q TerminalSource) !TerminalSample {
	if q.kept != 'machine-1' || q.offset !in [i64(0), 1] { return error('unexpected target') }
	b := if q.offset == 0 { 'x'.bytes() } else { []u8{} }
	return TerminalSample{ history: TerminalHistory{ data: b, next: 1 } }
}

fn testsuite_begin() {
	if os.args.len != 3 || os.args[1] != '--interrupt-vroom-terminal' { return }
	root := os.getwd()
	if !os.file_name(root).starts_with('vroom-terminal-worker-') { exit(2) }
	phase := os.args[2]
	s := interrupt_store(root) or { exit(3) }
	send := interrupted_send()
	if phase == 'other' {
		p := s.interrupted(send.task) or { exit(4) }
		proof := os.read_file('device-receipt') or { exit(5) }
		if p.token != proof || p.input.len != 0 { exit(6) }
		tools := s.tools(fn (_ TerminalEffect) !TerminalOutcome {
			exit(7)
		}, device_echo)
		for call in [send, TerminalCall{ ...send, task: 'different' },
			TerminalCall{ kind: 'close', number: 1, task: 'close' }] {
			if _ := tools.execute(call) {
				exit(8)
			} else {
				if err.msg() != store_uncertain { exit(9) }
			}
		}
		exit(70)
	}
	if phase !in ['dispatch', 'readback'] { exit(10) }
	h := s.tools(fn [root, phase] (e TerminalEffect) !TerminalOutcome {
		if e.input.bytestr() != 'x' || e.kept != 'machine-1' || os.exists('device-receipt') {
			exit(11)
		}
		os.write_file('device-receipt', e.token) or { exit(12) }
		// Another worker races the still-running call, before a machine reply.
		if run_terminal_worker(root, 'other') != 70 { exit(13) }
		if phase == 'dispatch' { exit(71) }
		return TerminalOutcome{ token: e.token, applied: true }
	}, fn (q TerminalSource) !TerminalSample {
		if q.offset != 0 || q.kept != 'machine-1' { exit(14) }
		exit(72)
	})
	h.execute(send) or { exit(15) }
	exit(16)
}

fn test_terminal_exit_during_send_and_readback() ! {
	for phase in ['dispatch', 'readback'] {
		root := os.join_path(os.temp_dir(), 'vroom-terminal-worker-' + rand.uuid_v4())
		os.mkdir(root, mode: 0o700)!
		defer { os.rmdir_all(root) or {} }
		started := interrupt_store(root)!
		started.register_window('program', 'dev', '/w', 'build', 'machine-1')!
		code := run_terminal_worker(root, phase)
		expected := if phase == 'dispatch' { 71 } else { 72 }
		assert code == expected, 'Unexpected worker exit at ${phase}: ${code}'
		s := interrupt_store(root)!
		h := s.tools(no_terminal_effect, device_echo)
		c := interrupted_send()
		assert s.restore_window('program')!.offset == 0
		if phase == 'dispatch' {
			if _ := h.execute(c) {
				assert false
			} else {
				assert err.msg() == store_uncertain
			}
			pending := s.interrupted(c.task)!
			proof := os.read_file(os.join_path(root, 'device-receipt'))!
			assert pending.token == proof && pending.kind == 'send' && pending.input.len == 0
			s.reconcile(c.task, TerminalOutcome{ token: proof, applied: true })!
		}
		if _ := s.interrupted(c.task) {
			assert false
		}
		replay := h.execute(c)!
		assert replay.replay && replay.output == 'x' && replay.terminal == 'program'
		assert s.restore_window('program')!.offset == 1
		again := h.execute(TerminalCall{ kind: 'read', task: 'new', number: 1 })!
		assert !again.replay && again.output == ''
		println('PASS process exit at ${phase}, competing worker blocked, one device receipt, replay and new cursor')
	}
}
