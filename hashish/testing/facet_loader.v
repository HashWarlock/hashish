module testing

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import hashish.internal.roomplugins
import os
import sync

pub type FacetLayout = roomplugins.FacetLayout
pub type FacetInput = roomplugins.NativeFacet
pub type FacetDependency = roomplugins.NativeDependency
pub type FacetGenerator = roomplugins.NativeGenerator

@[params]
pub struct FacetOptions {
pub:
	dependencies []FacetDependency
	generators   []FacetGenerator
	// Trusted namespaces relative to root, e.g. ['modules'] for modules.labels.
	import_roots []string
}

// A loader owns one checkout. Only the test host may link an
// implementation or select a reviewed V facet for compilation.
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

fn scan_checkout(root string, path string, layout FacetLayout, options FacetOptions) !roomplugins.NativeCheckout {
	if options.dependencies.len > 64 || options.import_roots.len > 64 || options.generators.len > 64 { return error(unavailable) }
	deps := options.dependencies.map(roomplugins.NativeDependency(it))
	imports := roomplugins.NativeImports{ roots: options.import_roots }
	generators := options.generators.map(roomplugins.NativeGenerator(it))
	return roomplugins.native_checkout(root, path, roomplugins.FacetLayout(layout), deps, imports, generators) or {
		return error(unavailable)
	}
}

pub fn facet_inputs(root string, path string, layout FacetLayout, options FacetOptions) ![]FacetInput {
	found := scan_checkout(root, path, layout, options)!
	return found.facets.map(FacetInput(it))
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
	options FacetOptions
	id     nativefs.LocalIdentity
	gate   &sync.Mutex = sync.new_mutex()
mut:
	links  map[string]LinkedFacet
	busy   map[string]&BuildFlight
	ready  map[string]Plugin
	closed bool
	guarded bool
	retained []string
}

@[noinit]
pub struct FacetLoader {
	state &BuildState
	baseline roomplugins.NativeCheckout
}

pub fn facet_loader(root string, path string, layout FacetLayout, links []LinkedFacet, options FacetOptions) !FacetLoader {
	if root == '' || root.contains('\x00') || links.len > 192 { return error(unavailable) }
	base := os.abs_path(root)
	id := nativefs.environment_directory(base) or { return error(unavailable) }
	mut state := &BuildState{
		root: base
		path: path
		layout: layout
		id: id
		options: options.snapshot()!
	}
	baseline := state.checkout()!
	snapshot := baseline.facets.map(FacetInput(it))
	for link in links {
		key := link.input.digest
		if !model.valid_digest(key) || key in state.links || link.input !in snapshot {
			return error(unavailable)
		}
		state.links[key] = link
	}
	return FacetLoader{state, baseline}
}

fn (s &BuildState) inspect() ![]FacetInput {
	return s.checkout()!.facets.map(FacetInput(it))
}

fn (s &BuildState) checkout() !roomplugins.NativeCheckout {
	s.gate.lock()
	closed := s.closed
	s.gate.unlock()
	if closed { return error(unavailable) }
	if (nativefs.environment_directory(s.root) or { return error(unavailable) }) != s.id {
		return error(unavailable)
	}
	entries := scan_checkout(s.root, s.path, s.layout, s.options)!
	if (nativefs.environment_directory(s.root) or { return error(unavailable) }) != s.id {
		return error(unavailable)
	}
	return entries
}

fn checked_plugin(input FacetInput, plug Plugin) !Plugin {
	if approved := plug.approved {
		if !approved() { return error(unavailable) }
	}
	return checked_copy(input, plug)!
}

fn checked_copy(input FacetInput, plug Plugin) !Plugin {
	if plug.name != input.name || plug.provider || (plug.repository != '' && plug.repository != input.repository) {
		return error(unavailable)
	}
	if input.kind == 'worker' && (plug.start != none || plug.command != none || plug.server != none || plug.compiled_server != none || plug.declarations.len != 0) {
		return error(unavailable)
	}
	if input.kind != 'worker' && (plug.worker != none || plug.tools.len != 0) {
		return error(unavailable)
	}
	rows := selected(Options{ plugins: [Plugin{ ...plug, repository: input.repository }] })!
	return rows[0]
}

// A batch rescans the complete checkout before returning any row.
// Individual lookups must recheck the input here. New builds always
// recheck it before publishing to the cache in either mode.
fn (mut s BuildState) resolve(input FacetInput, batch bool) !Plugin {
	key := input.digest
	s.gate.lock()
	link := s.links[key] or {
		s.gate.unlock()
		return error(unavailable)
	}
	ready := contracts.fixture_import_ready(key in s.links, input.unresolved)
	match contracts.fixture_facet_start(!s.closed, ready, link.input == input,
		key in s.ready, key in s.busy) {
		1 {
			value := s.ready[key]
			s.gate.unlock()
			plug := checked_plugin(input, value)!
			if !batch && input !in s.inspect()! { return error(unavailable) }
			return plug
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
			plug := checked_plugin(input, value)!
			if !batch && input !in s.inspect()! { return error(unavailable) }
			return plug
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
	approved := contracts.fixture_import_ready(key in s.links, input.unresolved)
	if !contracts.fixture_facet_release(!s.closed, approved, input in current,
		plug.name == input.name, input.kind == 'worker', plug.worker != none) {
		return error(unavailable)
	}
	s.ready[key] = plug
	job.result = plug
	return checked_copy(input, plug)!
}

pub fn (l FacetLoader) plugin_facet(folder string, kind string) !Plugin {
	mut s := l.state
	for input in s.inspect()! {
		if input.folder == folder && input.kind == kind {
			plug := s.resolve(input, false)!
			if plug.web != none { return error(unavailable) }
			return plug
		}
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
		plug := s.resolve(input, true) or {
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

fn (mut s BuildState) kept_digests(retire bool, final_check bool) ![]string {
	s.gate.lock()
	defer { s.gate.unlock() }
	if !contracts.fixture_exit_retain(s.closed, final_check, s.guarded) { return error(unavailable) }
	if s.closed { return s.retained.clone() }
	keys := s.ready.keys()
	if retire {
		if s.guarded && !final_check { s.retained = keys }
		s.closed = true
		s.ready.clear()
		s.links.clear()
	}
	return keys
}

// Callbacks never run under the cache lock. Retiring before the audit
// prevents any build still in flight from becoming a new kept result.
fn (l FacetLoader) audit(retire bool, final_check bool) ![]string {
	mut s := l.state
	used := s.kept_digests(retire, final_check)!
	if (nativefs.environment_directory(s.root) or { return error(unavailable) }) != s.id {
		return error(unavailable)
	}
	changed := l.baseline.changed_inputs(s.root, used)
	if (nativefs.environment_directory(s.root) or { return error(unavailable) }) != s.id {
		return error(unavailable)
	}
	return changed
}

pub fn (l FacetLoader) changed_inputs() ![]string {
	return l.audit(false, false)!
}

pub fn (l FacetLoader) close_checked() ! {
	changed := l.audit(true, false)!
	if changed.len != 0 { return error('Plugin inputs changed: ' + changed.join(', ')) }
}

pub fn (l FacetLoader) close() {
	mut s := l.state
	s.kept_digests(true, false) or {}
}

// Compose the two host facets from one discovery snapshot. Rechecking
// the complete checkout prevents a mixed server and worker generation.
pub fn (l FacetLoader) server_plugin(folder string) !Plugin {
	mut s := l.state
	inputs := s.inspect()!
	plugin := s.combine_folder(inputs, folder)!
	if inputs != s.inspect()! { return error(unavailable) }
	return plugin
}

fn (mut s BuildState) combine_folder(inputs []FacetInput, folder string) !Plugin {
	mut parts := map[string]Plugin{}
	for input in inputs {
		if input.folder != folder || !input.enabled || input.kind !in ['server', 'worker'] { continue }
		parts[input.kind] = s.resolve(input, true)!
	}
	if parts.len == 0 { return error(unavailable) }
	s.gate.lock()
	closed := s.closed
	s.gate.unlock()
	if closed { return error(unavailable) }
	if parts.len == 1 { return parts.values()[0] }
	api := parts['server'] or { return error(unavailable) }
	worker := parts['worker'] or { return error(unavailable) }
	if api.name != worker.name || api.repository != worker.repository || worker.worker == none {
		return error(unavailable)
	}
	return Plugin{ ...api, worker: worker.worker, tools: worker.tools.clone() }
}
