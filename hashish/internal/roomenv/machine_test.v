module roomenv

import os
import rand
import time

// Behavioral counterparts to the local-machine cases in
// apps/roam/plugins/environments/test/e2e.test.ts at the pinned revision.
struct Holding {
mut:
	generation i64  = 1
	member     bool = true
	work       bool = true
	live       bool = true
	approved   bool = true
	shell      bool = true
	expires    i64  = 4102444800000
	reloading  bool
	cancelled  bool
	polls      int
	events     []string
}

fn selection() !Selection {
	root := os.join_path(os.temp_dir(), 'vroom-device-' + rand.uuid_v4())
	os.mkdir_all(os.join_path(root, 'project', 'sub'))!
	shell := $if windows {
		os.join_path(os.getenv_opt('ProgramFiles') or { 'C:\\Program Files' }, 'Git', 'usr', 'bin', 'bash.exe')
	} $else { '/bin/sh' }
	return Selection{
		root:      root
		folder:    'project'
		principal: 'sha256:' + 'f'.repeat(64)
		product:   'inventory'
		room:      '00000000-0000-0000-0000-000000000021'
		machine:   'this-device'
		programs:  {
			'sh': shell
		}
		shell:     'sh'
		variables: {
			'PATH': if os.user_os() == 'windows' { os.dir(shell) } else { '/bin:/usr/bin' }
		}
	}
}

fn policy(mut p Holding) fn (Request) Grant {
	return fn [mut p] (r Request) Grant {
		p.events << r.action
		return Grant{
			member:     p.member
			live:       p.live
			machine:    r.machine == 'this-device' || r.machine == 'other'
			work:       p.work
			approved:   p.approved && r.product == 'inventory' && r.folder == 'project'
				&& r.principal == 'sha256:' + 'f'.repeat(64) && r.room == '00000000-0000-0000-0000-000000000021'
			shell:      p.shell
			generation: p.generation
			expires_ms: p.expires
			reloading:  p.reloading
		}
	}
}

fn finish(mut proc Process) !(int, string, string) {
	mut text := ''
	mut diagnostic := ''
	for {
		packet := proc.poll(false)!
		text += packet.stdout
		diagnostic += packet.stderr
		if !packet.running { return packet.exit_code, text, diagnostic }
		time.sleep(time.millisecond)
	}
	return error('missing exit')
}

fn test_other_machine_missing_never_waits_or_falls_back() ! {
	s := selection()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &Holding{ reloading: true }
	if _ := await_machine(Selection{ ...s, machine: 'other' }, policy(mut p), fn [mut p] () bool {
		p.polls++
		return false
	}) {
		assert false
	} else {
		assert err.msg() == lost
	}
	assert p.polls == 0
}

fn test_local_wait_rechecks_work_and_cancellation() ! {
	s := selection()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &Holding{ reloading: true }
	env := await_machine(s, policy(mut p), fn [mut p] () bool {
		p.polls++
		p.generation++
		p.reloading = false
		return true
	})!
	assert p.polls == 1
	assert env.prompt() == 'Tools run on this-device in project.'
	p.reloading = true
	if _ := await_machine(s, policy(mut p), fn [mut p] () bool {
		p.polls++
		return false
	}) {
		assert false
	} else {
		assert err.msg() == 'aborted'
	}
	assert p.polls == 2
	if _ := await_machine(s, policy(mut p), fn [mut p] () bool {
		p.reloading = false
		p.work = false
		return true
	}) {
		assert false
	} else {
		assert err.msg() == lost
	}
	assert env.prompt() == 'No machine is available.'
}

fn test_machine_runs_in_selected_folder_then_withdraws_and_reloads() ! {
	s := selection()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &Holding{}
	env := select_machine(s, policy(mut p))!
	cmd := Command{ shell: true, args: ['pwd; printf message > proof.txt; printf diagnostic >&2; exit 7'] }
	mut job := env.start(cmd)!
	code, text, diagnostic := finish(mut job)!
	assert code == 7
	assert text.replace('\\', '/').trim_space().ends_with('/project')
	assert diagnostic == 'diagnostic'
	assert env.read_text('proof.txt')! == 'message'
	assert !os.exists(os.join_path(s.root, 'proof.txt'))
	p.work = false
	if _ := env.start(cmd) {
		assert false
	} else {
		assert err.msg() == lost
	}
	assert env.prompt() == 'No machine is available.'
	p.work = true
	p.generation++
	if _ := env.start(cmd) {
		assert false
	} else {
		assert err.msg() == lost
	}
	current := select_machine(s, policy(mut p))!
	mut second := current.start(Command{ program: 'sh', args: ['-c', 'pwd'], cwd: 'sub' })!
	rc, location, _ := finish(mut second)!
	assert rc == 0
	assert location.replace('\\', '/').trim_space().ends_with('/project/sub')
	assert 'exec' in p.events
}

fn test_environment_loss_stops_active_work_before_delivery() ! {
	s := selection()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &Holding{}
	env := select_machine(s, policy(mut p))!
	env.write_file('confidential', 'secret'.bytes())!
	mut file := env.open_binary('confidential', false)!
	mut watch := env.watch([Target{ path: 'confidential' }], 10)!
	mut proc := env.start(Command{ shell: true, args: ['printf secret; sleep 2'], timeout_ms: 3000 })!
	p.work = false
	if _ := proc.poll(false) {
		assert false
	} else {
		assert err.msg() == lost
	}
	assert proc.closed
	if _ := file.read(0, 10, false) {
		assert false
	} else {
		assert err.msg() == lost
	}
	assert watch.poll() == Change{ kind: 'failed', code: lost }
	assert watch.poll().kind == ''
	file.close()
	p.work = true
	p.expires = 1
	if _ := env.open_binary('confidential', false) {
		assert false
	} else {
		assert err.msg() == lost
	}
	p.expires = 4102444800000
	p.shell = false
	if _ := env.start(Command{ program: 'sh', args: ['-c', 'true'] }) {
		assert false
	} else {
		assert err.msg() == lost
	}
	p.shell = true
	p.approved = false
	if _ := env.start(Command{ shell: true, args: ['true'] }) {
		assert false
	} else {
		assert err.msg() == lost
	}
	p.approved = true
	p.member = false
	if _ := select_machine(s, policy(mut p)) {
		assert false
	} else {
		assert err.msg() == lost
	}
	p.member = true
	p.live = false
	if _ := env.read_text('confidential') {
		assert false
	} else {
		assert err.msg() == lost
	}
}

fn test_directory_replacement_and_nonmember_do_not_disclose_context() ! {
	s := selection()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &Holding{}
	env := select_machine(s, policy(mut p))!
	folder := os.join_path(s.root, s.folder)
	os.rename(folder, os.join_path(s.root, 'retired'))!
	os.mkdir(folder)!
	os.write_file(os.join_path(folder, 'other'), 'replacement')!
	if _ := env.read_text('other') {
		assert false
	} else {
		assert err.msg() == lost
	}
	assert env.prompt() == 'No machine is available.'
	if _ := select_machine(Selection{ ...s, principal: 'sha256:' + 'b'.repeat(64) }, policy(mut p)) {
		assert false
	} else {
		assert err.msg() == lost
	}
}

fn test_output_spill_counts_a_partial_line_and_keeps_raw_bytes() ! {
	s := selection()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &Holding{}
	env := select_machine(s, policy(mut p))!
	for limit in [1, 2] {
		mut job := env.start(Command{ shell: true, args: ["printf 'a\\nb'"], spill: Spill{ after_bytes: 32, after_lines: limit } })!
		code, text, _ := finish(mut job)!
		assert code == 0 && text == 'a\nb'
		path := job.spill_path()!
		if limit == 1 {
			assert env.read_text(path)! == text
		} else {
			assert path == ''
		}
	}
}

fn test_cancellation_stops_delivery_and_prevents_side_effects() ! {
	s := selection()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &Holding{}
	config := Selection{ ...s, cancelled: fn [p] () bool { return p.cancelled } }
	env := select_machine(config, policy(mut p))!
	mut job := env.start(Command{ shell: true, args: ['printf secret; sleep 2'] })!
	mut watch := env.watch([Target{ path: '.' }], 10)!
	p.cancelled = true
	if _ := job.poll(false) {
		assert false
	} else {
		assert err.msg() == 'aborted'
	}
	assert job.closed
	assert watch.poll() == Change{ kind: 'failed', code: 'aborted' }
	assert watch.poll().kind == ''
	env.write_file('after', [u8(7)]) or { assert err.msg() == 'aborted' }
	assert !os.exists(os.join_path(s.root, s.folder, 'after'))
	if _ := select_machine(config, policy(mut p)) {
		assert false
	} else {
		assert err.msg() == 'aborted'
	}
}
