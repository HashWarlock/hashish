module testing

import crypto.rand as cryptorand
import hashish.internal.contracts
import hashish.internal.roomregistry
import json2

pub struct Actor {
pub:
	kind    string
	id      string
	sign_in string
}

pub type Handler = fn (Actor, string, json2.Any) !json2.Any

fn (s &Instance) live() bool {
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.active
}

// A short lease prevents removal while native code uses the directory.
// Stop invalidates sign-ins immediately and drains the remaining leases.
fn (mut s Instance) enter() ! {
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active { return error(unavailable) }
	s.work.add(1)
}

pub fn (h Host) on_close(cleanup Cleanup) ! {
	mut s := h.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active || s.clients.len >= 256 { return error(unavailable) }
	s.clients << cleanup
}

pub fn (h Host) token(kind string, id string) !string {
	mut s := h.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	if !contracts.fixture_issue(s.plan.tier == 3, s.active,
		kind in ['person', 'worker'] && label(id), s.issued.len) {
		return error(unavailable)
	}
	value := cryptorand.bytes(32)!.hex()
	session := if kind == 'person' { cryptorand.bytes(12)!.hex() } else { '' }
	s.issued[value] = Actor{kind, id, session}
	return value
}

// A synthetic identity belongs to this one instance only. Never inject
// this lookup into a production service. A fixture can explicitly opt in
// to a private loopback listener for this one test server.
pub fn (h Host) authenticate(header string) ?Actor {
	s := h.instance
	if header.len > 256 { return none }
	parts := header.fields()
	bearer := parts.len == 2 && parts[0].to_lower() == 'bearer' && header == header.trim_space()
	key := if bearer { parts[1] } else { '' }
	s.gate.lock()
	defer { s.gate.unlock() }
	if !contracts.fixture_identity(s.plan.tier == 3, s.active, bearer, key in s.issued) {
		return none
	}
	return s.issued[key] or { return none }
}

fn (mut s Instance) acquire(kind Kind) !roomregistry.Registry {
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active { return error(unavailable) }
	worker := s.plan.tier == 2
	if (worker && kind == .server_runtime) || (!worker && kind in [.worker_runtime, .worker_busy]) {
		return error(unavailable)
	}
	return s.table(kind)!
}

pub fn (h Host) registry(kind Kind) !View {
	mut s := h.instance
	s.enter()!
	defer { s.work.done() }
	view := s.acquire(kind)!.read()!
	if !s.live() { return error(unavailable) }
	return view
}

fn (mut s Instance) count(name string) {
	if !s.plan.recording { return }
	s.gate.lock()
	defer { s.gate.unlock() }
	s.counters[name]++
}

pub fn (h Host) count(name string) !int {
	s := h.instance
	if !s.plan.recording { return error(unavailable) }
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.counters[name]
}

// A direct test of one plugin has the corresponding host principal. An
// end-to-end test server requires its own synthetic sign-in. The handler
// owns any further role checks and receives the resolved principal.
pub fn (h Host) command(header string, key string, args json2.Any) !json2.Any {
	mut s := h.instance
	s.enter()!
	defer { s.work.done() }
	actor := match s.plan.tier {
		1 { Actor{'server', '', ''} }
		2 { Actor{'worker', s.plan.session, ''} }
		else { h.authenticate(header) or { return error(unavailable) } }
	}
	table := s.acquire(.server_commands)!
	s.count('command')
	answer := table.command(key, fn [s, actor, args] (entry roomregistry.Entry) !json2.Any {
		action := s.handlers[entry.owner.plugin + '/' + entry.owner.object_type] or {
			return error(unavailable)
		}
		if !s.live() { return error(unavailable) }
		return action(actor, entry.item.reference, args)!
	}) or { return error(unavailable) }
	if s.plan.tier == 3 {
		current := h.authenticate(header) or { return error(unavailable) }
		if current != actor { return error(unavailable) }
	} else if !s.live() {
		return error(unavailable)
	}
	return answer
}

// All callers of stop, close and restart serialize on lifecycle. Native
// callbacks must return before the owner waits on their own host.
fn (mut s Instance) shutdown(crashed bool) {
	if s.ended { return }
	s.gate.lock()
	s.active = false
	if s.on_idle != none { s.runner.end() }
	s.issued.clear()
	cancel_sessions := s.cancel_sessions
	s.cancel_sessions = none
	s.gate.unlock()
	if cancel := cancel_sessions { cancel() }
	s.policies.signal()
	s.thing_activity.stop()
	s.work.done()
	s.work.wait()
	// The store goes away first on a crash, while its invocations
	// still have durable running reservations. A normal stop records
	// each reservation as stopped instead.
	if jobs := s.retirements {
		jobs.shutdown(crashed) or { s.cleanup_failed('Things job cleanup failed') }
		s.retirements = none
	}
	for client in s.clients {
		client() or { s.cleanup_failed('client cleanup failed') }
	}
	s.clients.clear()
	if listener := s.listener {
		listener.wait()
		if s.hold_failed { s.cleanup_failed('object cleanup failed') }
		s.listener = none
	}
	if bound := s.things {
		bound.service.close() or { s.cleanup_failed('Things cleanup failed') }
		s.things = none
	}
	for end in s.cleanups.reverse() {
		end() or { s.cleanup_failed('plugin cleanup failed') }
	}
	s.cleanups.clear()
	for _, table in s.tables {
		table.close() or { s.cleanup_failed('registry cleanup failed') }
	}
	s.tables.clear()
	s.handlers.clear()
	s.isolated.clear()
	s.prompt.clear()
	s.ended = true
}

// Simulate loss of a test server with outstanding Things jobs. Reopen
// with restart(). Only this fixture store skips its graceful checkpoint.
pub fn (h Host) crash() ! {
	mut s := h.instance
	s.lifecycle.lock()
	defer { s.lifecycle.unlock() }
	if s.plan.tier != 3 { return error(unavailable) }
	s.shutdown(true)
	if s.failed { return error(failed_stop) }
}

pub fn (h Host) stop() ! {
	mut s := h.instance
	s.lifecycle.lock()
	defer { s.lifecycle.unlock() }
	s.shutdown(false)
	if s.failed { return error(failed_stop) }
}

pub fn (h Host) restart() !Host {
	mut s := h.instance
	s.lifecycle.lock()
	defer { s.lifecycle.unlock() }
	if s.plan.tier != 3 { return error(unavailable) }
	s.shutdown(false)
	if !contracts.fixture_handoff(s.plan.tier == 3, s.ended, s.failed, s.handed, s.removed, s.tree.intact()) {
		return error(unavailable)
	}
	// The host has drained every publisher and caller. Only the last
	// accepted factory may start in the new private instance.
	mut plugins := s.plan.plugins.clone()
	for i, plugin in plugins {
		if slot := s.commands[plugin.name] {
			if binary := slot.binary {
				plugins[i] = Plugin{ ...plugin, compiled_server: binary, approved: binary.permitted }
			} else {
				plugins[i] = Plugin{ ...plugin, server: slot.factory }
			}
		}
	}
	next := start(Plan{ ...s.plan, plugins: plugins }, s.tree)!
	// Stopped servers no longer accept edits. Pass the same generation
	// with the private tree, before anyone can acquire the next host.
	mut target := next.instance
	for key, mut slot in target.commands {
		previous := s.commands[key] or { continue }
		slot.current.version = previous.current.version
	}
	target.sources = s.sources.clone()
	target.revision = s.revision
	s.handed = true
	return next
}

pub fn (h Host) close() ! {
	mut s := h.instance
	s.lifecycle.lock()
	defer { s.lifecycle.unlock() }
	s.shutdown(false)
	// The receiving server may already have removed the tree. A stale
	// handle must neither touch the new owner's data nor follow a rename.
	owned := !s.handed && !s.removed && s.tree.intact()
	match contracts.fixture_dispose(s.ended, s.handed, s.removed, owned) {
		0 { return error(failed_stop) }
		2 {
			s.tree.remove()!
			s.removed = true
		}
		else {}
	}
	if s.failed { return error(failed_stop) }
}
