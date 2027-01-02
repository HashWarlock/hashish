module roomenv

import hashish.internal.contracts
import time

// Trusted caller-supplied messages. Never interpolate a command, raw
// output, launch error, argument or environment value into a failure.
pub struct ProgramTexts {
pub:
	start   string = 'Could not start program.'
	long    string = 'Program timed out.'
	much    string = 'Program output exceeded the limit.'
	stopped string = 'Program stopped.'
}

pub struct ProgramOptions {
pub:
	max_bytes int = 1048576
	cancelled fn () bool = never_cancelled
	texts     ProgramTexts
}

// An empty reason indicates completion, including nonzero exit codes.
// Both streams are private binary data. The host must not log them.
pub struct ProgramResult {
pub:
	reason    string
	message   string
	exit_code int = -1
	stdout    []u8
	stderr    []u8
}

pub fn (_ ProgramResult) str() string { return '[private program result]' }

fn (options ProgramOptions) failure(reason string) ProgramResult {
	text := match reason {
		'long' { options.texts.long }
		'much' { options.texts.much }
		'stopped' { options.texts.stopped }
		else { options.texts.start }
	}
	return ProgramResult{reason: reason, message: text}
}

fn (options ProgramOptions) interrupted(why string) ProgramResult {
	return options.failure(if why == 'timeout' { 'long' } else { 'stopped' })
}

// Reuse the machine's explicit executable map, cwd, grant, stdin close,
// deadline and process-group cleanup. Never spill either pipe to a file.
pub fn (e Environment) run_program(command Command, options ProgramOptions) ProgramResult {
	if options.cancelled() || e.selection.cancelled() { return options.failure('stopped') }
	if command.spill != none || !contracts.settings_fits(options.max_bytes, 0, 0) {
		return options.failure('start')
	}
	mut p := e.start(command) or {
		if err.msg() in ['aborted', lost] { return options.failure('stopped') }
		return options.failure('start')
	}
	defer { p.close() }
	mut out := []u8{}
	mut diag := []u8{}
	for {
		p.validate(options.cancelled()) or { return options.interrupted(err.msg()) }
		running, a, b := p.child.poll() or { return options.failure('start') }
		p.validate(options.cancelled()) or { return options.interrupted(err.msg()) }
		if !contracts.settings_fits(options.max_bytes, out.len, a.len)
			|| !contracts.settings_fits(options.max_bytes, diag.len, b.len) {
			return options.failure('much')
		}
		if a.len > 0 { out << a.bytes() }
		if b.len > 0 { diag << b.bytes() }
		if !running {
			code := p.child.finish()
			p.validate(options.cancelled()) or { return options.interrupted(err.msg()) }
			return ProgramResult{exit_code: code, stdout: out, stderr: diag}
		}
		if a.len == 0 && b.len == 0 { time.sleep(time.millisecond) }
	}
	return options.failure('stopped')
}
