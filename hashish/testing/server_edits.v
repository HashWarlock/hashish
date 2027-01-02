module testing

import hashish.internal.contracts
import json2
import sync
import time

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
mut:
	facet ?ServerFacet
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
	binary  ?CompiledServer
	current &CommandEdition
	failed  bool
}

fn start_commands(factory ServerFactory, runtime Runtime, binary ?CompiledServer) !&CommandSlot {
	facet := factory(runtime) or { return error(unavailable) }
	if image := binary {
		if !image.permitted() {
			facet.close() or { return error(failed_stop) }
			return error(unavailable)
		}
	}
	return &CommandSlot{
		factory: factory
		binary: binary
		current: &CommandEdition{facet: facet, version: 1}
	}
}

fn (mut slot CommandSlot) acquire() !(&CommandEdition, Handler) {
	slot.gate.lock()
	defer { slot.gate.unlock() }
	if slot.current.retired || slot.current.calls >= 65536 { return error(unavailable) }
	facet := slot.current.facet or { return error(unavailable) }
	slot.current.calls++
	return slot.current, facet.command
}

// Permission callbacks run outside the lock. A grant for an edition
// replaced during the callback cannot authorize its successor.
fn (slot &CommandSlot) permits_hooks() bool {
	slot.gate.lock()
	version := slot.current.version
	binary := slot.binary
	slot.gate.unlock()
	current := binary or { return false }
	if !current.permitted() { return false }
	slot.gate.lock()
	defer { slot.gate.unlock() }
	return !slot.current.retired && slot.current.version == version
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
	// A returning caller can still hold the edition after its last use.
	// Move ownership out of that record before invoking plugin code. The
	// final disposer owns both callbacks even if cleanup itself fails.
	mut closing := ?ServerFacet(none)
	if last {
		edition.closed = true
		closing = edition.facet
		edition.facet = none
	}
	same := contracts.swap_reply(!edition.retired, edition.version, slot.current.version,
		!slot.current.retired)
	slot.gate.unlock()
	if facet := closing { slot.dispose(facet)! }
	if returned && !same { return error(unavailable) }
}

fn (mut slot CommandSlot) call(actor Actor, name string, value json2.Any) !json2.Any {
	mut edition, command := slot.acquire()!
	answer := command(actor, name, value) or {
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

struct CommandBuild {
	factory ServerFactory @[required]
	binary ?CompiledServer
	state ?&BuildState
	began i64
	lease i64
}

// Compare immutable build facts under the slot gate. No trust callback,
// checkout scan or process start can run with this lock held.
fn (slot &CommandSlot) accepts(next CommandBuild) bool {
	previous := slot.binary or {
		return contracts.fixture_server_edit(false, next.binary != none, false, false, false, false)
	}
	candidate := next.binary or { return false }
	a := previous.image.build.input
	b := candidate.image.build.input
	return contracts.fixture_server_edit(true, true, previous.origin == candidate.origin,
		a.folder == b.folder && a.repository == b.repository && a.name == b.name
		&& a.kind == 'server' && b.kind == 'server' && b.enabled,
		previous.image.spec.members == candidate.image.spec.members, a.digest != b.digest)
}

fn (slot &CommandSlot) ready(next CommandBuild, expected int) bool {
	slot.gate.lock()
	defer { slot.gate.unlock() }
	return !slot.current.retired && slot.current.version == expected && slot.accepts(next)
}

fn (mut s Instance) install_command(mut slot CommandSlot, expected int, next CommandBuild,
	facet ServerFacet) !&CommandEdition {
	s.gate.lock()
	defer { s.gate.unlock() }
	review := s.inspect_bases()!
	if binary := next.binary {
		state := next.state or { return error(unavailable) }
		s.gate.unlock()
		current := binary.approval_deadline()
		inputs := state.inspect() or { []FacetInput{} }
		// Match apply_workers' loader -> server lock order. V's default
		// Windows build reports false from Mutex.try_lock even when free.
		// Wait without the server gate and recheck expiry after both locks.
		state.gate.lock()
		defer { state.gate.unlock() }
		s.gate.lock()
		if binary.image.build.input !in inputs { return error(unavailable) }
		if !contracts.plugin_publish(next.began, time.now().unix(), next.lease, current, state.closed) {
			return error(unavailable)
		}
		return s.publish_command(mut slot, expected, next, facet, review.changed.len)!
	}
	return s.publish_command(mut slot, expected, next, facet, review.changed.len)!
}

// Caller holds the host gate and, for a compiled update, the loader gate.
fn (s &Instance) publish_command(mut slot CommandSlot, expected int, next CommandBuild,
	facet ServerFacet, changed int) !&CommandEdition {
	slot.gate.lock()
	defer { slot.gate.unlock() }
	old := slot.current
	if !slot.accepts(next) || !contracts.swap_publish(s.active && !old.retired, old.version, expected,
		s.tree.intact(), changed) { return error(unavailable) }
	slot.factory = next.factory
	slot.binary = next.binary
	slot.current = &CommandEdition{facet: facet, version: expected + 1}
	return old
}

// An unsuccessful setup leaves the old edition running. Publication is
// conditional on the original revision and private tree still being live.
// An error reported during retirement never rolls back a published edit.
pub fn (h Host) apply_server(plugin string, expected int, factory ServerFactory) !int {
	return h.replace_commands(plugin, expected, CommandBuild{factory: factory})!
}

// A reviewed executable must be replaced by another approved executable
// from the same checkout. Client requests can never supply the loader.
pub fn (l FacetLoader) apply_server(host Host, expected int, folder string) !int {
	s := l.state
	mut name := ''
	for plugin in host.instance.plan.plugins {
		original := plugin.compiled_server or { continue }
		if original.image.build.input.folder != folder { continue }
		origin := BuildOrigin{s.root, s.id, s.path, s.layout}
		if original.origin != origin
			|| host.server_revision(plugin.name)! != expected { return error(unavailable) }
		name = plugin.name
		break
	}
	if name == '' { return error(unavailable) }
	plug := l.plugin_facet(folder, 'server')!
	binary := plug.compiled_server or { return error(unavailable) }
	if binary.image.build.input.folder != folder || plug.name != name
		|| binary.image.spec.name != name { return error(unavailable) }
	began := time.now().unix()
	lease := binary.approval_deadline()
	if lease <= began { return error(unavailable) }
	return host.replace_commands(plug.name, expected, CommandBuild{
		factory: binary.start
		binary: binary
		state: s
		began: began
		lease: lease
	})!
}

fn (h Host) replace_commands(plugin string, expected int, next CommandBuild) !int {
	mut s := h.instance
	s.enter()!
	defer { s.work.done() }
	mut slot := s.command_slot(plugin)!
	if !slot.ready(next, expected) || !contracts.swap_publish(s.live(), h.server_revision(plugin)!, expected, s.tree.intact(),
		h.record_bases()!.changed.len) { return error(unavailable) }
	runtime := Runtime{'server', s.plan.session, s.plan.idle_ms, s.tree.dirs, none}
	facet := next.factory(runtime) or { return error(unavailable) }
	mut previous := s.install_command(mut slot, expected, next, facet) or {
		slot.dispose(facet)!
		return error(unavailable)
	}
	slot.release(mut previous, false)!
	return expected + 1
}
