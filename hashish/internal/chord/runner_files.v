module chord

// Cancellation of a runner storage pass can win up to the deletion
// boundary. Once claimed, only the actual filesystem result can settle it.
import context
import hashish.internal.contracts
import hashish.internal.storage
import sync

pub fn runner_session_name(name string) bool {
	if name.len !in 1 .. 129 { return false }
	return contracts.runner_directory(name.len, name[0].is_alnum(),
		name.bytes().all(it.is_alnum() || it in [`-`, `_`]), storage.windows_component(name), true)
}

@[heap]
pub struct RunnerFilePass {
	gate &sync.Mutex = sync.new_mutex()
mut:
	cancelled bool
	begun     bool
}

pub fn (mut p RunnerFilePass) abandon() bool {
	p.gate.lock()
	defer { p.gate.unlock() }
	if contracts.runner_file_wait(true, p.begun) != 2 { return false }
	p.cancelled = true
	return true
}

pub fn (mut p RunnerFilePass) claim(ctx context.Context, allowed bool, stopped bool, drained bool, same bool) bool {
	p.gate.lock()
	defer { p.gate.unlock() }
	mut current := ctx
	cancelled := p.cancelled || current.err() !is none
	if !contracts.runner_delete_ready(allowed, stopped, drained, same, cancelled, p.begun) {
		return false
	}
	p.begun = true
	return true
}
