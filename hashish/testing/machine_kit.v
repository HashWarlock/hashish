module testing

import hashish.internal.contracts

pub struct MachineUnderTest {
pub:
	machine string
	connect fn (string) !MachineConnection @[required]
	cleanup Cleanup = no_cleanup
}

pub struct CommandResult {
pub:
	exit_code int
	output    string
}

// The connector owns all operations. No path is resolved or program
// launched by the test runner on behalf of a remote machine.
pub struct MachineConnection {
pub:
	windows bool
	home    string
	hidden  []string
	kind    fn (string) !string                  @[required]
	exec    fn ([]string, string) !CommandResult @[required]
	temp    fn (string) !string                  @[required]
	join    fn (string, string) !string          @[required]
	write   fn (string, string) !                @[required]
	read    fn (string) !string                  @[required]
	remove  fn (string) !                        @[required]
	close   Cleanup @[required]
}

pub fn machine_connector_cases(name string, setup fn () !MachineUnderTest) !CaseReport {
	return run_cases[MachineUnderTest](name, ['home', 'command', 'file', 'hidden', 'reconnect'],
		setup, machine_case)
}

fn machine_case(m MachineUnderTest, id string) !Verdict {
	if id == 'reconnect' {
		first := m.connect(m.machine)!
		first.close()!
	}
	host := m.connect(m.machine)!
	answer := host.check_machine(id) or { false }
	host.close()!
	return verdict(answer)
}

fn full_on_machine(path string, windows bool) bool {
	drive := path.len >= 3 && path[0].is_letter() && path[1] == `:` && path[2] in [
		`/`,
		`\\`,
	]
	mut share := false
	if path.starts_with('\\\\') {
		parts := path[2..].replace('\\', '/').split_nth('/', 3)
		share = parts.len >= 2 && parts[0] != '' && parts[1] != ''
	}
	return contracts.kit_path(windows, path.starts_with('/'), drive, share)
}

fn (h MachineConnection) check_machine(id string) !bool {
	match id {
		'home' { return full_on_machine(h.home, h.windows) && h.kind(h.home)! == 'directory' }
		'command' {
			cmd := if h.windows {
				['cmd', '/c', 'echo pi']
			} else {
				['sh', '-c', 'echo pi; exit 3']
			}
			result := h.exec(cmd, h.home)!
			return contracts.kit_command(h.windows, result.exit_code, result.output.trim_space() == 'pi')
		}
		'file' {
			dir := h.temp('pi-roam-machine-kit-')!
			ok := h.round_trip(dir) or { false }
			h.remove(dir)!
			return ok
		}
		'hidden' { return h.hidden.all(full_on_machine(it, h.windows)) }
		'reconnect' { return h.kind(h.home)! != '' }
		else { return false }
	}
}

fn (h MachineConnection) round_trip(dir string) !bool {
	file := h.join(dir, 'note.txt')!
	h.write(file, 'π on a machine\n')!
	return h.read(file)! == 'π on a machine\n'
}
