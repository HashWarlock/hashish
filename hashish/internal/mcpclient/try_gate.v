module mcpclient

import sync.stdatomic

// V's Mutex.try_lock returns false unconditionally on Windows without
// -d windows_7. A callback can reenter on the same thread, so waiting for
// release would deadlock. Always share a pointer across copies of a handle.
@[heap]
struct TryGate {
mut:
	held stdatomic.AtomicVal[u32]
}

fn (mut gate TryGate) enter() bool {
	return gate.held.compare_and_swap(0, 1)
}

fn (mut gate TryGate) leave() {
	gate.held.store(0)
}
