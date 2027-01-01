module nativeprocess

import os
import rand
import time

const room_child = '--test-room-process'
const room_private = 'HASHISH_TEST_ROOM_PARENT_ONLY'

fn room_test_args() []string {
	return [room_child, 'argv', '', 'two words', 'trailing slash\\', 'a"b', '\\\\"', 'tab\there',
		'東京 🪐', '%SystemRoot%', r'$HOME', 'a&b|c']
}

fn room_test_env() map[string]string {
	mut env := {
		'HASHISH_TEST_ROOM_VISIBLE': 'allowed = 7'
	}
	$if windows {
		env['SystemRoot'] = os.getenv('SystemRoot')
		env['PATH'] = os.getenv('PATH')
	}
	return env
}

// Re-exec the test binary itself. No shell commands or external helpers.
fn testsuite_begin() {
	$if !windows {
		if os.file_name(os.executable()) == 'room-test-mcp' {
			if room_group_leader() || os.getenv('HASHISH_MCP_GUARD') != '' { exit(27) }
			os.fd_write(1, 'R')
			time.sleep(20 * time.second)
			exit(28)
		}
		if os.file_name(os.executable()) == 'room-test-extension' {
			if !room_group_leader() {
				mut refused := false
				enter_room_group() or { refused = true }
				if !refused { exit(24) }
			}
			os.fd_write(1, if room_group_leader() { 'own' } else { 'shared' })
			time.sleep(20 * time.second)
			exit(18)
		}
	}
	if os.args.len < 3 || os.args[1] != room_child { return }
	match os.args[2] {
		'descriptors' {
			$if !windows {
				if os.fd_dup(os.args[3].int()) >= 0 { exit(26) }
			}
			os.fd_write(1, 'isolated')
			exit(0)
		}
		'argv' {
			if os.args[1..] != room_test_args() { exit(11) }
			if os.getenv('HASHISH_TEST_ROOM_VISIBLE') != 'allowed = 7' { exit(12) }
			if os.getenv(room_private) != '' { exit(13) }
			os.fd_write(1, 'ok')
			exit(0)
		}
		'exit' {
			os.fd_write(1, 'final')
			os.fd_write(2, 'private')
			exit(19)
		}
		'extension' {
			$if !windows {
				if !room_group_leader() || room_interrupted() { exit(21) }
				if os.args[4] == 'managed' {
					enter_room_group() or { exit(25) }
				}
				mut task := launch(os.args[3], '/dev/null') or { exit(22) }
				timer := time.new_stopwatch()
				mut group := ''
				for timer.elapsed() < 5 * time.second {
					alive, chunk, _ := task.poll() or { break }
					group += chunk
					if !alive || group in ['shared', 'own'] { break }
					time.sleep(time.millisecond)
				}
				// Simulate the extension exchange exhausting its time budget.
				task.close()
				os.fd_write(1, group + ':' + room_interrupted().str())
				exit(0)
			}
			exit(23)
		}
		'burst' {
			for _ in 0 .. 17 {
				os.fd_write(1, 'o'.repeat(8193))
				os.fd_write(2, 'e'.repeat(8191))
			}
			exit(0)
		}
		'hold' {
			os.fd_write(1, 'R')
			timer := time.new_stopwatch()
			for timer.elapsed() < 20 * time.second {
				data, eof := link_input() or { exit(14) }
				if data != '' { exit(15) }
				if eof {
					os.fd_write(1, 'EOF')
					exit(0)
				}
			}
			exit(16)
		}
		else { exit(17) }
	}
}

fn drain_room_test_child(mut child RoomProcess) !(string, int) {
	timer := time.new_stopwatch()
	mut output := ''
	mut diagnostics := 0
	for {
		if timer.elapsed() > 10 * time.second { return error('Room process did not finish') }
		alive, chunk, count := child.poll()!
		assert chunk.len <= 4096 && count >= 0 && count <= 4096
		output += chunk
		diagnostics += count
		if !alive { return output, diagnostics }
		if chunk.len == 0 && count == 0 { time.sleep(time.millisecond) }
	}
	return error('Unexpected end of worker poll')
}

fn await_room_test_child(mut child RoomProcess) ! {
	timer := time.new_stopwatch()
	for {
		if timer.elapsed() > 10 * time.second { return error('Room process did not start') }
		alive, chunk, count := child.poll()!
		assert alive && count == 0
		if chunk == 'R' { break }
		assert chunk == ''
		time.sleep(time.millisecond)
	}
	// The child has nothing more to write until it receives EOF.
	alive, chunk, count := child.poll()!
	assert alive && chunk == '' && count == 0
}

fn test_room_process_executes_literal_argv_and_an_explicit_environment() ! {
	previous := os.getenv_opt(room_private)
	os.setenv(room_private, 'parent', true)
	defer {
		if value := previous {
			os.setenv(room_private, value, true)
		} else {
			os.unsetenv(room_private)
		}
	}
	mut child := launch_room(room_test_args(), room_test_env())!
	defer { child.close() }
	out, diagnostics := drain_room_test_child(mut child)!
	assert child.finish() == 0
	assert out == 'ok' && diagnostics == 0
}

fn test_map_room_requires_atomic_descriptor_isolation() ! {
	$if linux {
		if isnil(room_closefrom()) {
			if mut unexpected := launch_map_room(room_test_args(), room_test_env()) {
				unexpected.close()
				assert false, 'A descriptor snapshot is unsafe for the threaded host'
			}
			return
		}
	}
	// POSIX dup deliberately clears FD_CLOEXEC. Keep the descriptor well
	// above any reused by the runtime before the child reaches this test.
	mut extra := []int{}
	defer {
		for fd in extra { os.fd_close(fd) }
	}
	mut probe := -1
	$if !windows {
		for probe < 32 {
			probe = os.fd_dup(1)
			assert probe >= 0
			extra << probe
		}
	}
	mut child := launch_map_room([room_child, 'descriptors', probe.str()], room_test_env())!
	defer { child.close() }
	out, diagnostics := drain_room_test_child(mut child)!
	assert child.finish() == 0 && out == 'isolated' && diagnostics == 0
	$if !windows {
		// Only the child closes these descriptors.
		copy := os.fd_dup(probe)
		assert copy >= 0
		os.fd_close(copy)
	}
}

fn test_room_process_reports_early_exit_and_drains_diagnostics_as_counts() ! {
	mut child := launch_room([room_child, 'exit'], room_test_env())!
	defer { child.close() }
	out, diagnostics := drain_room_test_child(mut child)!
	assert out == 'final' && diagnostics == 7
	assert child.finish() != 0
	assert child.observed_exit() && !child.ended_by_signal() && child.control_closed()
	child.shutdown()
	child.close()
}

fn test_room_process_polls_full_pipes_in_bounded_chunks() ! {
	mut child := launch_room([room_child, 'burst'], room_test_env())!
	defer { child.close() }
	out, diagnostics := drain_room_test_child(mut child)!
	assert child.finish() == 0
	assert out == 'o'.repeat(17 * 8193)
	assert diagnostics == 17 * 8191
}

fn test_room_process_sibling_does_not_inherit_control_pipe() ! {
	mut first := launch_room([room_child, 'hold'], room_test_env())!
	defer { first.close() }
	mut second := launch_room([room_child, 'hold'], room_test_env())!
	defer { second.close() }
	await_room_test_child(mut first)!
	await_room_test_child(mut second)!
	first.shutdown()
	first.shutdown()
	out, count := drain_room_test_child(mut first)!
	assert first.finish() == 0 && out == 'EOF' && count == 0
	assert first.observed_exit() && !first.ended_by_signal() && first.control_closed()
	alive, chunk, stderr_count := second.poll()!
	assert alive && chunk == '' && stderr_count == 0
	second.shutdown()
	tail, diagnostics := drain_room_test_child(mut second)!
	assert second.finish() == 0 && tail == 'EOF' && diagnostics == 0
}

fn test_room_process_kill_and_early_close_are_idempotent() ! {
	mut child := launch_room([room_child, 'hold'], room_test_env())!
	defer { child.close() }
	mut sibling := launch_room([room_child, 'hold'], room_test_env())!
	defer { sibling.close() }
	await_room_test_child(mut child)!
	await_room_test_child(mut sibling)!
	assert !child.observed_exit() && !child.control_closed()
	child.kill()
	child.kill()
	assert child.finish() !in [0, 16], 'Child must be killed before its own timeout'
	assert child.observed_exit() && child.ended_by_signal()
	child.shutdown()
	child.close()
	if _, _, _ := child.poll() {
		assert false, 'Polled after close'
	}
	sibling.shutdown()
	out, count := drain_room_test_child(mut sibling)!
	assert sibling.finish() == 0 && out == 'EOF' && count == 0
	mut early := launch_room([room_child, 'hold'], room_test_env())!
	early.close()
	early.close()
}

fn test_room_process_rejects_unrepresentable_arguments_and_environment() {
	bad := [u8(255)].bytestr()
	for arg in ['bad\x00arg', bad] {
		if mut child := launch_room([room_child, 'exit', arg], room_test_env()) {
			child.close()
			assert false
		}
	}
	mut invalid := [{
		'': 'value'
	}, {
		'a=b': 'c'
	}, {
		'a\x00b': 'c'
	}, {
		'a': 'b\x00c'
	}, {
		'a': bad
	}, {
		bad: 'a'
	}]
	$if windows {
		invalid << {
			'Path': 'one'
			'PATH': 'two'
		}
	}
	for env in invalid {
		if mut child := launch_room([room_child, 'exit'], env) {
			child.close()
			assert false
		}
	}
}

fn test_room_process_managed_extension_timeout_requests_group_cleanup() ! {
	$if !windows {
		root := os.join_path(os.temp_dir(), 'room-group-' + rand.uuid_v4())
		os.mkdir(root, mode: 0o700)!
		defer { os.rmdir_all(root) or {} }
		path := os.join_path(root, 'room-test-extension')
		os.cp(os.executable(), path)!
		os.chmod(path, 0o700)!
		for mode in ['standalone', 'managed'] {
			mut env := room_test_env()
			env['HASHISH_ROOM_BINDING'] = 'synthetic'
			mut child := launch_room([room_child, 'extension', path, mode], env)!
			defer { child.close() }
			out, count := drain_room_test_child(mut child)!
			assert child.finish() == 0 && count == 0
			assert out == if mode == 'managed' { 'shared:true' } else { 'own:false' }
		}
		assert !room_interrupted()
	}
}

fn test_mcp_guard_fails_closed_without_affecting_a_sibling() ! {
	$if !windows {
		root := os.join_path(os.temp_dir(), 'mcp-group-' + rand.uuid_v4())
		os.mkdir(root, mode: 0o700)!
		defer { os.rmdir_all(root) or {} }
		path := os.join_path(root, 'room-test-mcp')
		os.cp(os.executable(), path)!
		os.chmod(path, 0o700)!
		resolve := fn [path] () !string {
			return path
		}
		mut first := launch_mcp(resolve)!
		defer { first.close() }
		mut other := launch_mcp(resolve)!
		defer { other.close() }
		await_room_test_child(mut first)!
		await_room_test_child(mut other)!
		assert first.guard_pid > 1 && first.guard_pid != other.guard_pid
		assert first.guard_fd >= 0 && first.guard_fd != other.guard_fd
		// Wait for the supervisor to act without polling or closing the peer.
		os.fd_close(first.guard_fd)
		first.guard_fd = -1
		timer := time.new_stopwatch()
		for {
			reserved, live := mcp_guard_status(first.guard_pid)
			assert reserved
			if !live { break }
			if timer.elapsed() > 5 * time.second { return error('Guard retained a writer') }
			time.sleep(time.millisecond)
		}
		mut lost := false
		first.poll() or {
			assert err.msg() == 'Worker lifetime lost'
			lost = true
		}
		assert lost
		first.close()
		assert first.ended_by_signal() && first.guard_pid == 0
		alive, text, errors := other.poll()!
		assert alive && text == '' && errors == 0 && !other.observed_exit()
		other.close()
		assert other.guard_pid == 0
	}
}

fn test_mcp_guard_rejects_a_revoked_launch() ! {
	if mut child := launch_mcp(fn () !string {
		return error('Revoked')
	}) {
		child.close()
		assert false, 'A revoked launch must release its guard without a peer'
	} else {
		assert err.msg() == 'Revoked'
	}
}
