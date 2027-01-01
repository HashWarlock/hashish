module roomenv

import hashish.internal.contracts

// A fixed-format notification stream. No command output or registry
// values are stored. Each nonblank line, including ready, requests a read.
@[noinit]
pub struct RegistrySignals {
	start i64
mut:
	content bool
	ready   bool
	ended   bool
}

pub fn registry_signals(start_ms i64) !RegistrySignals {
	if start_ms < 0 { return error(invalid_setting) }
	return RegistrySignals{start: start_ms}
}

pub fn (mut s RegistrySignals) output(chunk string) int {
	if s.ended { return 0 }
	mut count := 0
	for byte in chunk {
		if byte == `\n` {
			if s.content {
				count++
				s.ready = true
			}
			s.content = false
		} else if !byte.is_space() {
			s.content = true
		}
	}
	return count
}

pub fn (mut s RegistrySignals) timeout(now_ms i64) bool {
	if s.ready || !contracts.settings_due(s.start, now_ms, true) { return false }
	return s.finish()
}

// True only for the first unexpected end. The owner forwards it to
// broken(watch). Explicit cancellation never counts as a failure.
pub fn (mut s RegistrySignals) finish() bool {
	if s.ended { return false }
	s.ended = true
	return true
}

pub fn (mut s RegistrySignals) stop() {
	s.ended = true
}
