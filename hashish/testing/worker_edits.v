module testing

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { str_field }
import json2

// A test executable links the implementations. The fixture accepts no
// source text, dynamic libraries or file names from the model.
pub type WorkerAction = fn (string, json2.Any) !json2.Any
pub type WorkerFactory = fn (Runtime) !WorkerFacet

pub struct WorkerFacet {
	mark ?&contracts.GenerationMark
pub:
	actions  map[string]WorkerAction
	sections map[string]string
	close    Cleanup @[required]
}

// A load error reports only trusted plugin names. Valid sibling edits may
// already be active. Call worker_versions to see the exact running set.
pub struct WorkerFailure {
	Error
pub:
	plugins []string
}

pub fn (e WorkerFailure) msg() string {
	return 'Worker setup failed [' + e.plugins.join(', ') + ']'
}

pub struct WorkerEdit {
pub:
	plugin string
	load   WorkerFactory @[required]
}

struct Source {
	name     string
	revision int
	load     WorkerFactory @[required]
}

struct Scripts {
	revision int
	sources  []Source
}

fn (h Host) server_scripts(names []string) !Scripts {
	s := h.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active || s.plan.tier != 3 { return error(unavailable) }
	mut sources := []Source{}
	for name in names {
		if source := s.sources[name] { sources << source }
	}
	return Scripts{s.revision, sources}
}

pub fn (h Host) worker_revision() !int {
	return h.server_scripts([])!.revision
}

// Publish one generation of compiled test factories. Handlers, grants,
// tool schemas, selection and repository membership stay on the server.
pub fn (h Host) apply_workers(expected int, edits []WorkerEdit) !int {
	mut s := h.instance
	s.gate.lock()
	defer { s.gate.unlock() }
	if edits.len > 64 { return error(unavailable) }
	// The checkout callback can run between validation and publication.
	batch := edits.clone()
	mut names := map[string]bool{}
	mut valid := true
	for edit in batch {
		if !label(edit.plugin) || edit.plugin !in s.sources { valid = false }
		names[edit.plugin] = true
	}
	next := contracts.fixture_worker_revision(s.active && s.plan.tier == 3, expected, s.revision,
		batch.len, valid, names.len == batch.len)
	if next == 0 { return error(unavailable) }
	review := s.inspect_bases()!
	if !contracts.fixture_base_publish(next, s.active && expected == s.revision, review.changed.len) { return error(unavailable) }
	for edit in batch { s.sources[edit.plugin] = Source{edit.plugin, next, edit.load} }
	s.revision = next
	return next
}

struct Object {
	source Source
	facet  WorkerFacet
	images WorkerImages
}

// Always drain every acquired object, even if another cleanup failed.
fn retire(objects []Object) ! {
	mut failed := false
	for obj in objects.reverse() {
		obj.images.end()
		obj.facet.close() or { failed = true }
	}
	if failed { return error(failed_stop) }
}

fn (w &Worker) validate_actions(obj Object) ! {
	mut declared := 0
	mut exact := true
	for key, binding in w.bindings {
		if binding.owner != obj.source.name { continue }
		declared++
		if key !in obj.facet.actions { exact = false }
	}
	if !contracts.fixture_worker_actions(declared, obj.facet.actions.len, exact) {
		return error(unavailable)
	}
}

fn prompt_text(base map[string]string, objects []Object) !string {
	if base.len > 64 { return error(unavailable) }
	mut parts := map[string]json2.Any{}
	for key, text in base {
		if !label(key) || text.len > 8192 { return error(unavailable) }
		parts[key] = text
	}
	for obj in objects {
		if obj.facet.sections.len > 64 - parts.len { return error(unavailable) }
		for key, text in obj.facet.sections {
			if !label(key) || key in parts || text.len > 8192 { return error(unavailable) }
			parts[key] = text
		}
	}
	return model.encode({
		'role':     json2.Any('system')
		'sections': parts
	})
}

// The caller holds the serial lock. User code never runs under either
// lifecycle gate. A stop, a newer edit or an intervening restart wins.
fn (mut w Worker) publish(scripts Scripts, objects []Object, prompt string,
	opening bool, pinned bool) ! {
	s := w.server
	w.gate.lock()
	defer { w.gate.unlock() }
	s.gate.lock()
	defer { s.gate.unlock() }
	if !contracts.fixture_worker_publish(s.active, w.closing, w.flight != none, opening, pinned,
		scripts.revision, s.revision) {
		return error(unavailable)
	}
	for obj in objects {
		for key, action in obj.facet.actions {
			// All keys were checked against this plugin's immutable declarations.
			mut binding := w.bindings[key] or { return error(unavailable) }
			binding.run = action
		}
	}
	// Retire handles before making replacement handlers visible.
	for i, old in w.objects {
		if i >= objects.len || old.source.revision != objects[i].source.revision {
			old.images.end()
		}
	}
	w.model.prompt = prompt
	w.scripts = scripts
	w.objects = objects.clone()
	if !opening { w.events << 'reload' }
}

// Load only changed objects for a hot reload. After a restart every object
// is new. The previous scripts remain available to re-create pending work.
fn (mut w Worker) load_workers(turn durable.TurnSession, opening bool) ! {
	ready := str_field(turn.view()!.as_map(), 'phase') == 'idle'
	mode := contracts.fixture_worker_source(w.server.live(), ready, opening, w.scripts.revision > 0)
	if mode == 0 || !w.tree.intact() { return error(unavailable) }
	scripts := if mode == 2 {
		w.scripts
	} else {
		Host{ instance: w.server }.server_scripts(w.enabled)!
	}
	mut retired := []Object{}
	mut loaded := []Object{}
	mut objects := []Object{}
	mut published := false
	mut failed := []string{}
	if !opening && scripts.sources.len != w.objects.len { return error(unavailable) }
	defer {
		if !published { retire(loaded) or { w.cleanup_failed = true } }
	}
	for i, source in scripts.sources {
		if !opening {
			old := w.objects[i]
			if old.source.name != source.name { return error(unavailable) }
			if old.source.revision == source.revision {
				objects << old
				continue
			}
		}
		if !w.server.live() { return error(unavailable) }
		images := worker_images(w, true)!
		rt := Runtime{'worker', w.session, 300000, w.tree.dirs, images}
		facet := source.load(rt) or {
			images.end()
			failed << source.name
			if opening { return WorkerFailure{ plugins: failed } }
			objects << w.objects[i]
			continue
		}
		if !opening { retired << w.objects[i] }
		loaded << Object{source, facet, images}
		obj := loaded.last()
		w.validate_actions(obj)!
		if obj.facet.sections.len > 64 { return error(unavailable) }
		objects << Object{source, WorkerFacet{
			...facet
			actions:  facet.actions.clone()
			sections: facet.sections.clone()
		}, images}
	}
	prompt := prompt_text(w.sections, objects)!
	if !w.tree.intact() { return error(unavailable) }
	// Pending receipts must remember what each plugin actually ran,
	// including old objects retained after a failed edit.
	accepted := Scripts{scripts.revision, objects.map(it.source)}
	w.publish(accepted, objects, prompt, opening, mode == 2)!
	// Publish diagnostics only for this accepted snapshot. A failed
	// candidate retains the running object and the rejected revision.
	w.failures.clear()
	for source in scripts.sources {
		if source.name in failed { w.failures[source.name] = source.revision }
	}
	published = true
	retire(retired) or {
		w.cleanup_failed = true
		return error(failed_stop)
	}
	if failed.len != 0 { return WorkerFailure{ plugins: failed } }
}

fn (mut w Worker) retire_workers() ! {
	old := w.objects.clone()
	w.objects = []Object{}
	retire(old) or {
		w.cleanup_failed = true
		return error(failed_stop)
	}
}

pub fn (h Harness) reload_workers() ! {
	mut w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	turn := w.current()!
	w.load_workers(turn, false)!
}

pub fn (h Harness) worker_revision() !int {
	w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	w.current()!
	return w.scripts.revision
}

pub fn (h Harness) worker_versions() !map[string]int {
	w := h.worker
	w.serial.lock()
	defer { w.serial.unlock() }
	w.current()!
	mut versions := map[string]int{}
	for source in w.scripts.sources { versions[source.name] = source.revision }
	return versions
}
