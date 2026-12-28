module roomenv

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.nativeprocess
import os
import rand
import time

pub struct Command {
pub:
	program    string
	args       []string
	cwd        string = '.'
	shell      bool
	timeout_ms int = 60000
	spill      ?Spill
}

pub struct Output {
pub:
	running   bool
	exit_code int
	stdout    string
	stderr    string
}

struct Decoder {
mut:
	started bool
	pending string
}

fn (mut d Decoder) push(data string, final bool) string {
	raw := d.pending + data
	decoded, left := decode_bytes(raw, final, !d.started)
	if raw.len > left.len { d.started = true }
	d.pending = left
	return decoded
}

@[noinit]
pub struct Process {
	env     Environment
	req     Request
	start   time.StopWatch
	timeout int
mut:
	child    &nativeprocess.EnvironmentProcess
	out      Decoder
	errs     Decoder
	closed   bool
	spill    ?Spill
	retained []u8
	lines    int
	publish  bool
	saved    string
}

// No string is implicitly handed to a shell. A shell call must be enabled
// both by the machine configuration and by the current operation grant.
pub fn (e Environment) start(command Command) !&Process {
	if command.timeout_ms < 1 || command.timeout_ms > 86400000 { return error(invalid) }
	if limits := command.spill {
		if limits.after_bytes < 0 || limits.after_lines < 0 { return error(invalid) }
	}
	name := if command.shell { e.selection.shell } else { command.program }
	if command.shell && name == '' { return error('shell_unavailable') }
	if command.shell && (command.program != '' || command.args.len != 1) {
		return error('spawn_error')
	}
	args := if command.shell { ['-c', command.args[0]] } else { command.args.clone() }
	is_shell := command.shell || (name != '' && name == e.selection.shell)
	req := Request{ ...e.selection.request('exec', command.cwd), program: name, args: args, shell: is_shell }
	e.require_access(req)!
	exe := e.selection.programs[name] or { return error('spawn_error') }
	mut valid := true
	mut size := i64(0)
	for arg in args {
		size += arg.len
		if size > 131072 || arg.contains_u8(0) || !utf8.validate_str(arg) {
			valid = false
			break
		}
	}
	folder := rooted(e.directory, command.cwd, false, false) or { return error('spawn_error') }
	if !os.is_dir(folder) { return error('spawn_error') }
	grant := e.check(Request{ ...req, args: req.args.clone() })
	if e.selection.cancelled() { return error('aborted') }
	if !contracts.env_spawn(e.current(req, grant), exe != '', valid, is_shell, grant.shell, args.len + 1) {
		return error(if valid { lost } else { 'spawn_error' })
	}
	mut proc := nativeprocess.launch_environment(exe, args, e.selection.variables, folder) or {
		return error('spawn_error')
	}
	e.require_access(req) or {
		proc.close()
		return err
	}
	return &Process{ env: e, req: req, start: time.new_stopwatch(), timeout: command.timeout_ms, child: proc, spill: command.spill }
}

pub fn (mut p Process) close() {
	if !p.closed {
		p.closed = true
		p.child.close()
		p.retained = []
	}
}

fn (mut p Process) validate(aborted bool) ! {
	cancelled := aborted || p.env.selection.cancelled()
	fresh := !p.closed && !cancelled && p.env.admitted(p.req)
	result := contracts.env_poll(p.closed, cancelled, fresh, p.start.elapsed().milliseconds(), p.timeout)
	if result == 0 { return }
	if result in [-3, -1] && p.publish && !p.env.selection.cancelled() && p.env.admitted(p.req) {
		p.save_output() or {
			p.close()
			return error('unknown')
		}
	}
	p.close()
	return error(match result {
		-3 { 'aborted' }
		-2 { lost }
		-1 { 'timeout' }
		else { invalid }
	})
}

// One non-blocking sample of each stream. A local consumer receives every
// byte, so even a windowed caller sees no synthetic gaps or guessed counts.
pub fn (mut p Process) poll(aborted bool) !Output {
	p.validate(aborted)!
	running, raw_out, raw_err := p.child.poll() or {
		p.close()
		return error('unknown')
	}
	if limits := p.spill {
		for part in [raw_out, raw_err] {
			if !contracts.env_resize(p.retained.len, part.len) {
				p.close()
				return error(invalid)
			}
			p.retained << part.bytes()
			p.lines += part.count('\n')
		}
		partial := p.retained.len > 0 && p.retained.last() != 10
		p.publish = contracts.env_spill(p.retained.len, p.lines, partial, limits.after_bytes, limits.after_lines) == 1
	}
	stdout := p.out.push(raw_out, !running)
	stderr := p.errs.push(raw_err, !running)
	p.validate(aborted)!
	if running { return Output{true, -1, stdout, stderr} }
	if p.publish {
		p.save_output() or {
			p.close()
			return error('unknown')
		}
	}
	code := p.child.finish()
	p.close()
	return Output{false, code, stdout, stderr}
}

pub struct Spill {
pub:
	after_bytes int
	after_lines int
}

fn (mut p Process) save_output() ! {
	if p.saved != '' { return }
	path := '.vroom-output-' + rand.uuid_v4()
	p.env.write_file(path, p.retained)!
	p.saved = path
}

// Paths remain relative to the selected machine and are subject to a
// fresh read grant. No partial output is exposed to a revoked holder.
pub fn (p &Process) spill_path() !string {
	p.env.require_access(p.req)!
	return p.saved
}
