module roomenv

import json2
import os
import rand
import time

struct ProgramScript {
	revision string
	runs     []ProgramRun
}

struct ProgramRun {
	file    string
	limit   int
	timeout int
	code    int
	reason  string
	message string
}

struct ProgramRights {
mut:
	work    bool = true
	shell   bool = true
	attempts int
}

fn sample_program_machine(root string, mut rights ProgramRights) !Environment {
	shell := $if windows {
		os.join_path(os.getenv_opt('ProgramFiles') or { 'C:\\Program Files' }, 'Git', 'usr', 'bin', 'bash.exe')
	} $else { '/bin/sh' }
	return select_machine(Selection{
		principal: 'sha256:' + 'e'.repeat(64)
		product: 'inventory'
		room: '00000000-0000-0000-0000-000000000021'
		machine: 'this-device'
		root: root
		shell: 'sh'
		programs: {'sh': shell}
		variables: {'PATH': if os.user_os() == 'windows' { os.dir(shell) } else { '/bin:/usr/bin' }}
	}, fn [mut rights] (req Request) Grant {
		if req.action == 'exec' { rights.attempts++ }
		return Grant{
			member: true
			live: true
			machine: req.machine == 'this-device'
			approved: req.action in ['select', 'exec']
			work: rights.work
			shell: rights.shell
			generation: 1
			expires_ms: 4102444800000
		}
	})!
}

fn test_pinned_program_outcomes() ! {
	// The original seven Pi tests assume POSIX programs.
	$if windows { return }
	data := $embed_file('@VMODROOT/hashish/internal/roomenv/testdata/pi-settings-program.json').to_string()
	script := json2.decode[ProgramScript](data, strict: true)!
	assert script.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert script.runs.len == 11
	root := os.join_path(os.temp_dir(), 'vroom-sample-' + rand.uuid_v4())
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	mut rights := &ProgramRights{}
	e := sample_program_machine(root, mut rights)!
	marker := os.join_path(root, 'started')
	has_perl := os.is_file('/usr/bin/perl')
	for index, row in script.runs {
		// Fixed synthetic programs only. The fixture selects a known case
		// and never supplies executable text, arguments, paths or a grant.
		body := match index {
			0 { 'pwd; read line || echo "no input" >&2; exit 3' }
			1 { 'head -c 4096 /dev/zero; sleep 10' }
			2 { 'head -c 4096 /dev/zero >&2; sleep 10' }
			3 { "trap '' TERM; echo excluded-output; sleep 10" }
			4 {
				// A separately grouped writer proves the reader closes
				// its pipes, even though group cleanup misses the writer.
				if has_perl {
					r"perl -e 'setpgrp(0,0) or die; alarm 8; $SIG{PIPE}=sub {open F, q(>closed) or die; close F; exit}; $|=1; while(1){print q(x); select undef,undef,undef,0.03}' & sleep 10"
				} else { '(echo x; sleep 10) & sleep 10' }
			}
			5, 6 { 'echo ready > started; sleep 10' }
			9 { 'true\0' }
			else { 'true' }
		}
		before := rights.attempts
		cmd := Command{
			program: if index in [7, 8] { 'missing' } else { 'sh' }
			args: ['-c', body, 'private-arg']
			timeout_ms: row.timeout
		}
		timer := time.new_stopwatch()
		res := e.run_program(cmd, ProgramOptions{
			max_bytes: row.limit
			cancelled: fn [index, marker] () bool {
				return index in [6, 10] || (index == 5 && os.exists(marker))
			}
			texts: ProgramTexts{
				start: 'test: could not start'
				long: 'test: took too long'
				much: 'test: printed too much'
				stopped: 'test: stopped'
			}
		})
		elapsed := timer.elapsed().milliseconds()
		assert res.exit_code == row.code && res.reason == row.reason, 'program ${index}'
		assert res.message == row.message
		assert res.str() == '[private program result]'
		if index == 0 {
			assert res.stdout.bytestr().trim_space() == os.real_path(root)
			assert res.stderr.bytestr() == 'no input\n'
		} else {
			assert res.stdout.len == 0 && res.stderr.len == 0
		}
		if index in [3, 4, 5] {
			assert elapsed < 5000
			println('${row.file} ${res.reason} after ${elapsed} ms')
		}
		if index == 4 && has_perl {
			closed := os.join_path(root, 'closed')
			for _ in 0 .. 200 {
				if os.exists(closed) { break }
				time.sleep(10 * time.millisecond)
			}
			assert os.exists(closed)
			println('detached writer observed pipe closure')
		}
		if index == 5 { assert os.exists(marker) }
		if index in [6, 10] { assert rights.attempts == before }
	}
}

fn test_program_binary_limits_and_revocation() ! {
	root := os.join_path(os.temp_dir(), 'vroom-sample-' + rand.uuid_v4())
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	mut rights := &ProgramRights{}
	e := sample_program_machine(root, mut rights)!
	cmd := Command{shell: true, args: [r"printf '\000\377'; printf '\200\001' >&2"], timeout_ms: 5000}
	both := e.run_program(cmd, ProgramOptions{max_bytes: 2})
	assert both.reason == '' && both.exit_code == 0
	assert both.stdout == [u8(0), 255] && both.stderr == [u8(128), 1]
	assert !both.str().contains('255')
	for limit in [0, 1] {
		over := e.run_program(cmd, ProgramOptions{max_bytes: limit})
		assert over.reason == 'much' && over.stdout.len == 0 && over.stderr.len == 0
	}
	empty := e.run_program(Command{shell: true, args: ['true']}, ProgramOptions{max_bytes: 0})
	assert empty.reason == '' && empty.exit_code == 0
	for limit in [-1, 16777217] {
		assert e.run_program(cmd, ProgramOptions{max_bytes: limit}).reason == 'start'
	}
	assert e.run_program(Command{...cmd, spill: Spill{}}, ProgramOptions{}).reason == 'start'
	assert os.ls(root)!.len == 0
	rights.shell = false
	assert e.run_program(cmd, ProgramOptions{}).reason == 'stopped'
	rights.shell = true
	marker := os.join_path(root, 'after-output')
	run := Command{shell: true, args: ['printf private; echo ready > after-output; sleep 8'], timeout_ms: 5000}
	res := e.run_program(run, ProgramOptions{
		cancelled: fn [mut rights, marker] () bool {
			if os.exists(marker) { rights.work = false }
			return false
		}
	})
	assert !rights.work && res.reason == 'stopped' && res.stdout.len == 0 && res.stderr.len == 0
}
