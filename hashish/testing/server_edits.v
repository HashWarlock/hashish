module testing

import hashish.internal.contracts
import json2
import sync

// Only linked test code installs a factory. The original command table
// remains authoritative. Reload never accepts names or code over Chord.
pub type ServerFactory = fn (Runtime) !ServerFacet

pub struct ServerFacet {
	mark ?&contracts.GenerationMark
pub:
	command Handler @[required]
	close   Cleanup @[required]
}

@[heap]
struct CommandEdition {
	facet ServerFacet
mut:
	version int
	calls   int
	retired bool
	closed  bool
}

@[heap]
struct CommandSlot {
	gate &sync.Mutex = sync.new_mutex()
mut:
	factory ServerFactory @[required]
	current &CommandEdition
	failed  bool
}

fn start_commands(factory ServerFactory, runtime Runtime) !&CommandSlot {
	facet := factory(runtime) or { return error(unavailable) }
	return &CommandSlot{
		factory: factory
		current: &CommandEdition{facet: facet, version: 1}
	}
}

fn (mut slot CommandSlot) acquire() !&CommandEdition {
	slot.gate.lock()
	defer { slot.gate.unlock() }
	if slot.current.retired || slot.current.calls >= 65536 { return error(unavailable) }
	slot.current.calls++
	return slot.current
}

fn (mut slot CommandSlot) dispose(facet ServerFacet) ! {
	facet.close() or {
		slot.gate.lock()
		slot.failed = true
		slot.gate.unlock()
		return error(failed_stop)
	}
}

// Decrement or retire under the same gate. Invoke the callback outside
// the gate, including when the owner of the last call is the disposer.
fn (mut slot CommandSlot) release(mut edition CommandEdition, returned bool) ! {
	slot.gate.lock()
	if returned {
		edition.calls--
	} else {
		edition.retired = true
	}
	last := contracts.swap_release(edition.retired, edition.closed, edition.calls)
	if last { edition.closed = true }
	same := contracts.swap_reply(!edition.retired, edition.version, slot.current.version,
		!slot.current.retired)
	slot.gate.unlock()
	if last { slot.dispose(edition.facet)! }
	if returned && !same { return error(unavailable) }
}

fn (mut slot CommandSlot) call(actor Actor, name string, value json2.Any) !json2.Any {
	mut edition := slot.acquire()!
	answer := edition.facet.command(actor, name, value) or {
		slot.release(mut edition, true)!
		return error(unavailable)
	}
	slot.release(mut edition, true)!
	return answer
}

fn (mut slot CommandSlot) end() ! {
	// Host shutdown has drained command and publication leases.
	mut current := slot.current
	slot.release(mut current, false)!
	if slot.failed { return error(failed_stop) }
}

fn (s &Instance) command_slot(plugin string) !&CommandSlot {
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.plan.tier != 3 || !s.active { return error(unavailable) }
	return s.commands[plugin] or { return error(unavailable) }
}

pub fn (h Host) server_revision(plugin string) !int {
	slot := h.instance.command_slot(plugin)!
	slot.gate.lock()
	defer { slot.gate.unlock() }
	if slot.current.retired { return error(unavailable) }
	return slot.current.version
}

fn (mut s Instance) install_command(mut slot CommandSlot, expected int, factory ServerFactory,
	facet ServerFacet) !&CommandEdition {
	s.gate.lock()
	defer { s.gate.unlock() }
	review := s.inspect_bases()!
	slot.gate.lock()
	defer { slot.gate.unlock() }
	old := slot.current
	if !contracts.swap_publish(s.active && !old.retired, old.version, expected,
		s.tree.intact(), review.changed.len) { return error(unavailable) }
	slot.factory = factory
	slot.current = &CommandEdition{facet: facet, version: expected + 1}
	return old
}

// An unsuccessful setup leaves the old edition running. Publication is
// conditional on the original revision and private tree still being live.
// An error reported during retirement never rolls back a published edit.
pub fn (h Host) apply_server(plugin string, expected int, factory ServerFactory) !int {
	mut s := h.instance
	s.enter()!
	defer { s.work.done() }
	mut slot := s.command_slot(plugin)!
	if !contracts.swap_publish(s.live(), h.server_revision(plugin)!, expected, s.tree.intact(),
		h.record_bases()!.changed.len) { return error(unavailable) }
	runtime := Runtime{'server', s.plan.session, s.plan.idle_ms, s.tree.dirs, none}
	facet := factory(runtime) or { return error(unavailable) }
	mut previous := s.install_command(mut slot, expected, factory, facet) or {
		slot.dispose(facet)!
		return error(unavailable)
	}
	slot.release(mut previous, false)!
	return expected + 1
}
