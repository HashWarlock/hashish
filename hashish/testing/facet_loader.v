module testing

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import hashish.internal.roomplugins
import os
import sync

pub type FacetLayout = roomplugins.FacetLayout
pub type FacetInput = roomplugins.NativeFacet

// A loader owns one checkout. A V test binary links its implementations
// explicitly. Neither a file in the checkout nor an incoming message can
// register code or supply an entry point.
pub struct LinkedFacet {
pub:
	input FacetInput
	build fn () !Plugin @[required]
}

pub struct WorkerScript {
pub:
	input  FacetInput
	built  string
	plugin ?Plugin
}

pub fn facet_inputs(root string, path string, layout FacetLayout) ![]FacetInput {
	found := roomplugins.native_facets(root, path, roomplugins.FacetLayout(layout)) or { return error(unavailable) }
	return found.map(FacetInput(it))
}

@[heap]
struct BuildFlight {
mut:
	done   &sync.WaitGroup = sync.new_waitgroup()
	result ?Plugin
}

@[heap]
struct BuildState {
	root   string
	path   string
	layout FacetLayout
	id     nativefs.LocalIdentity
	gate   &sync.Mutex = sync.new_mutex()
mut:
	links  map[string]LinkedFacet
	busy   map[string]&BuildFlight
	ready  map[string]Plugin
	closed bool
}

@[noinit]
pub struct FacetLoader {
	state &BuildState
}

pub fn facet_loader(root string, path string, layout FacetLayout, links []LinkedFacet) !FacetLoader {
	if root == '' || root.contains('\x00') || links.len > 192 { return error(unavailable) }
	base := os.abs_path(root)
	id := nativefs.environment_directory(base) or { return error(unavailable) }
	mut state := &BuildState{ root: base, path: path, layout: layout, id: id }
	snapshot := state.inspect()!
	for link in links {
		key := link.input.digest
		if !model.valid_digest(key) || key in state.links || link.input !in snapshot {
			return error(unavailable)
		}
		state.links[key] = link
	}
	return FacetLoader{state}
}

fn (s &BuildState) inspect() ![]FacetInput {
	s.gate.lock()
	closed := s.closed
	s.gate.unlock()
	if closed { return error(unavailable) }
	if (nativefs.environment_directory(s.root) or { return error(unavailable) }) != s.id {
		return error(unavailable)
	}
	entries := facet_inputs(s.root, s.path, s.layout)!
	if (nativefs.environment_directory(s.root) or { return error(unavailable) }) != s.id {
		return error(unavailable)
	}
	return entries
}

fn checked_plugin(input FacetInput, plug Plugin) !Plugin {
	if plug.name != input.name || plug.provider || (plug.repository != '' && plug.repository != input.repository) {
		return error(unavailable)
	}
	if input.kind == 'worker' && (plug.start != none || plug.command != none || plug.declarations.len != 0) {
		return error(unavailable)
	}
	if input.kind != 'worker' && (plug.worker != none || plug.tools.len != 0) {
		return error(unavailable)
	}
	rows := selected(Options{ plugins: [Plugin{ ...plug, repository: input.repository }] })!
	return rows[0]
}

fn (mut s BuildState) resolve(input FacetInput) !Plugin {
	key := input.digest
	s.gate.lock()
	link := s.links[key] or {
		s.gate.unlock()
		return error(unavailable)
	}
	match contracts.fixture_facet_start(!s.closed, key in s.links, link.input == input,
		key in s.ready, key in s.busy) {
		1 {
			value := s.ready[key]
			s.gate.unlock()
			if input !in s.inspect()! { return error(unavailable) }
			return checked_plugin(input, value)!
		}
		2 {
			task := s.busy[key] or {
				s.gate.unlock()
				return error(unavailable)
			}
			s.gate.unlock()
			mut done := task.done
			done.wait()
			value := task.result or { return error(unavailable) }
			if input !in s.inspect()! { return error(unavailable) }
			return checked_plugin(input, value)!
		}
		3 {}
		else {
			s.gate.unlock()
			return error(unavailable)
		}
	}
	mut job := &BuildFlight{}
	job.done.add(1)
	s.busy[key] = job
	s.gate.unlock()
	// No user callback runs with the cache locked. Every exit releases
	// waiters. A failure removes the flight, so the next call can retry.
	defer {
		s.gate.lock()
		s.busy.delete(key)
		job.done.done()
		s.gate.unlock()
	}
	raw := link.build() or { return error(unavailable) }
	plug := checked_plugin(input, raw)!
	current := s.inspect()!
	s.gate.lock()
	defer { s.gate.unlock() }
	if !contracts.fixture_facet_release(!s.closed, key in s.links, input in current,
		plug.name == input.name, input.kind == 'worker', plug.worker != none) {
		return error(unavailable)
	}
	s.ready[key] = plug
	job.result = plug
	return checked_plugin(input, plug)!
}

pub fn (l FacetLoader) plugin_facet(folder string, kind string) !Plugin {
	mut s := l.state
	for input in s.inspect()! {
		if input.folder == folder && input.kind == kind { return s.resolve(input)! }
	}
	return error(unavailable)
}

// A root discovery failure rejects the entire request. A failed build
// leaves a named row in the same order as the other workers.
pub fn (l FacetLoader) worker_scripts() ![]WorkerScript {
	mut s := l.state
	inputs := s.inspect()!
	mut rows := []WorkerScript{}
	for input in inputs {
		if input.kind != 'worker' || !input.enabled { continue }
		plug := s.resolve(input) or {
			rows << WorkerScript{ input: input, built: 'failed' }
			continue
		}
		rows << WorkerScript{ input: input, built: 'script', plugin: plug }
	}
	if inputs != s.inspect()! { return error(unavailable) }
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed { return error(unavailable) }
	return rows
}

// Install only workers that originally belonged to this test server.
// The server keeps its argument validators and tool contracts. A single
// missing link or unsupported edit rejects the batch before publication.
pub fn (l FacetLoader) apply_workers(server Host, expected int, folders []string) !int {
	if folders.len !in 1 .. 65 { return error(unavailable) }
	mut edits := []WorkerEdit{}
	for row in l.worker_scripts()! {
		if row.input.folder !in folders { continue }
		plug := row.plugin or { return error(unavailable) }
		factory := plug.worker or { return error(unavailable) }
		original := server.instance.plan.plugins.filter(it.name == plug.name)
		if original.len != 1 || original[0].repository != plug.repository
			|| original[0].tools.len != plug.tools.len {
			return error(unavailable)
		}
		for i, tool in plug.tools {
			declared := original[0].tools[i]
			if tool.name != declared.name || tool.version != declared.version
				|| tool.replay_safe != declared.replay_safe || tool.sequential != declared.sequential {
				return error(unavailable)
			}
		}
		edits << WorkerEdit{plug.name, factory}
	}
	if edits.len != folders.len { return error(unavailable) }
	// The cache gate and server gate never invoke a plugin here.
	s := l.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed { return error(unavailable) }
	return server.apply_workers(expected, edits)!
}

pub fn (l FacetLoader) close() {
	mut s := l.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.closed = true
	s.ready.clear()
	s.links.clear()
}
