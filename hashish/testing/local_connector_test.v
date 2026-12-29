module testing

import hashish.internal.roomenv
import os
import time

struct ConnectionLease {
mut:
	closed bool
}

fn local_connection(id string, root string) !MachineConnection {
	// Only the pinned command can run. Disable any user AutoRun command
	// in the Windows shell and pass an explicit child environment.
	windows := os.user_os() == 'windows'
	system := os.getenv_opt('SystemRoot') or { 'C:\\Windows' }
	program := if windows { 'cmd' } else { 'sh' }
	exe := if windows { os.join_path(system, 'System32', 'cmd.exe') } else { '/bin/sh' }
	vars := if windows {
		{
			'SystemRoot': system
		}
	} else {
		{
			'PATH': '/bin:/usr/bin'
		}
	}
	selection := roomenv.Selection{
		machine:   id
		principal: 'sha256:' + 'f'.repeat(64)
		product:   'billing'
		room:      '00000000-0000-0000-0000-000000000021'
		root:      root
		folder:    'home'
		shell:     program
		programs:  {
			program: exe
		}
		variables: vars
	}
	args := if windows { ['/d', '/c', 'echo pi'] } else { ['-c', 'echo pi; exit 3'] }
	mut lease := &ConnectionLease{}
	env := roomenv.select_machine(selection, fn [mut lease, program, args] (q roomenv.Request) roomenv.Grant {
		return roomenv.Grant{
			member:     q.principal == 'sha256:' + 'f'.repeat(64)
			live:       !lease.closed
			machine:    q.machine == 'this-device'
			work:       true
			approved:   q.product == 'billing' && q.folder == 'home'
			shell:      q.program == program && q.args == args
			generation: 1
			expires_ms: time.now().unix_milli() + 60000
		}
	})!
	home := env.canonical('.')!
	return MachineConnection{
		windows: windows
		home:    home
		hidden:  [os.join_path(home, '.test')]
		kind:    fn [env] (path string) !string { return env.file_info(path)!.kind }
		exec:    fn [env, windows] (cmd []string, cwd string) !CommandResult {
			mut flags := cmd[1..].clone()
			if windows { flags.prepend('/d') }
			mut process := env.start(roomenv.Command{ program: cmd[0], args: flags, cwd: cwd })!
			defer { process.close() }
			mut text := ''
			for {
				packet := process.poll(false)!
				text += packet.stdout + packet.stderr
				if !packet.running { return CommandResult{packet.exit_code, text} }
				time.sleep(time.millisecond)
			}
			return error('No exit code')
		}
		temp:    fn [env] (prefix string) !string {
			return env.canonical(env.create_temp_dir(prefix)!)!
		}
		join:    fn (dir string, file string) !string { return os.join_path(dir, file) }
		write:   fn [env] (path string, text string) ! { env.write_file(path, text.bytes())! }
		read:    fn [env] (path string) !string { return env.read_text(path)! }
		remove:  fn [env] (dir string) ! { env.remove(dir, true)! }
		close:   fn [mut lease, env] () ! {
			lease.closed = true
			if _ := env.file_info('.') { return error('Stale connection') }
		}
	}
}

fn local_subject() !MachineUnderTest {
	tree := make_tree()!
	return MachineUnderTest{
		machine: 'this-device'
		connect: fn [tree] (id string) !MachineConnection {
			return local_connection(id, tree.dirs.root)!
		}
		cleanup: fn [tree] () ! {
			empty := os.ls(tree.dirs.home) or { ['missing'] }
			tree.remove()!
			if empty.len != 0 { return error('Unreleased files') }
		}
	}
}

fn test_native_connector() ! {
	report := machine_connector_cases('Local environment', local_subject)!
	assert report.passed == ['home', 'command', 'file', 'hidden', 'reconnect']
	assert report.skipped.len == 0
	println('Local machine passed home, exit code, Unicode file, hidden path and scoped reconnect checks.')
}
