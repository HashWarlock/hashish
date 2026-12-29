module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import os
import sync
import time

// The host fixes the complete set of approved folder names and which
// of them are required startup bases. Changing that set requires restaging.
pub struct InstallScope {
pub:
	principal string
	product   string
	room      string
	layer     string
	plugins   []string
	required  []string
}

pub struct InstallGrant {
pub:
	member     bool
	active     bool
	approved   bool
	generation i64
	expires_ms i64
}

pub type InstallAuthorize = fn (InstallScope) InstallGrant

// A trusted, side-effect-free V adapter selects a preapproved native
// binding for this version. Never evaluate package code or execute a
// version as a command. The host publishes references only after review.
pub struct InstallBuild {
pub:
	plugin   string
	facets   []string
	digest   string
	versions map[string]string
	missing  []string
}

pub type InstallPrepare = fn (InstallBuild) !string

pub struct InstallStatus {
pub:
	plugin    string
	enabled   bool
	kind      string
	next      string
	reference string
}

pub struct InstallFailure {
pub:
	plugin  string
	reason  string
	missing []string
}

pub struct InstallWorkers {
pub:
	hosts      []string
	unreported []InstallFailure
}

pub struct InstallReport {
pub:
	states   []InstallStatus
	rebuilt  []string
	failures []InstallFailure
	workers  InstallWorkers
}

struct InstallState {
mut:
	sources  map[string]string
	loaded   map[string]InstalledVersion
	switches map[string]bool
	accepted map[string]string
	bindings map[string]string
	restart  map[string]string
}

@[heap]
struct InstallHost {
	root      string
	scope     InstallScope
	authorize InstallAuthorize @[required]
	prepare   InstallPrepare   @[required]
	grant     InstallGrant
	issued    i64
	gate      &sync.Mutex = sync.new_mutex()
mut:
	busy   bool
	closed bool
	state  InstallState
}

@[noinit]
pub struct FolderInstalls {
	host &InstallHost
}

fn (s InstallScope) copy_scope() InstallScope {
	return InstallScope{ ...s, plugins: s.plugins.clone(), required: s.required.clone() }
}

pub fn stage_folder_installs(root string, scope InstallScope, authorize InstallAuthorize,
	prepare InstallPrepare) !(FolderInstalls, InstallReport) {
	if scope.layer.len !in 1 .. 1025 || root == '' || root.contains('\x00') || !model.valid_principal(scope.principal)
		|| !roomfs.valid_product(scope.product) || !roomfs.valid_room(scope.room)
		|| scope.plugins.len !in 1 .. 129 || membership(scope.plugins).len != scope.plugins.len
		|| scope.required.len > scope.plugins.len || scope.required.any(it !in scope.plugins) {
		return error(install_refused)
	}
	issued := time.now().unix_milli()
	grant := authorize(scope.copy_scope())
	mut host := &InstallHost{
		root:      os.abs_path(root)
		scope:     scope.copy_scope()
		authorize: authorize
		prepare:   prepare
		issued:    issued
		grant:     grant
	}
	result := host.run(.stage, '', false)!
	return FolderInstalls{host}, result
}

enum InstallOperation {
	stage
	inspect
	recheck
	toggle
	apply
}

fn (mut h InstallHost) enter() ! {
	h.gate.lock()
	defer { h.gate.unlock() }
	if h.busy || h.closed { return error(install_refused) }
	h.busy = true
}

fn (mut h InstallHost) leave() {
	h.gate.lock()
	defer { h.gate.unlock() }
	h.busy = false
}

fn (mut h InstallHost) allowed() bool {
	g := h.authorize(h.scope.copy_scope())
	ok := contracts.facet_grant(g.member, g.active, g.approved, h.issued, time.now().unix_milli(),
		h.grant.generation, g.generation, h.grant.expires_ms, g.expires_ms)
	if !ok || !h.grant.member || !h.grant.active || !h.grant.approved {
		h.closed = true
		h.state = InstallState{}
		return false
	}
	return true
}

fn (h &InstallHost) draft(s InstallSnapshot, op InstallOperation, target string, on bool) !(InstallState, []State) {
	same := op == .stage || s.sources == h.state.sources
	mut next := InstallState{
		sources:  s.sources.clone()
		loaded:   h.state.loaded.clone()
		switches: h.state.switches.clone()
		accepted: h.state.accepted.clone()
		bindings: h.state.bindings.clone()
		restart:  h.state.restart.clone()
	}
	if op in [.toggle, .recheck] {
		if target == '' { return error(install_refused) }
		if op == .toggle {
			s.selection(h.scope, next.switches, target, on, same)!
			next.switches[target] = on
		} else if !contracts.install_target(target in s.members, same, true, 0) {
			return error('Review plugin changes before Apply')
		}
	}
	states := s.selection(h.scope, next.switches, '', false, same)!
	return next, states
}

// Group preparation is all-or-nothing. Failures are recorded even for a
// worker with no connected host. Never put adapter error text in a report.
fn (mut h InstallHost) prepare_group(s InstallSnapshot, names []string, index map[string]Plugin) !(map[string]string, []InstallFailure, []InstallFailure) {
	mut ready := map[string]string{}
	mut failures := []InstallFailure{}
	mut workers := []InstallFailure{}
	for name in names {
		if !h.allowed() { return error(install_refused) }
		member := s.members[name]
		input := member.build(index[name].facets)
		ref := h.prepare(input) or { '' }
		result := contracts.install_failure(model.plan_id(ref) || model.valid_digest(ref),
			'worker' in index[name].facets)
		if result == 0 {
			ready[name] = ref
			continue
		}
		reason := if input.missing.len > 0 { 'missing_dependency' } else { 'build_failed' }
		failures << InstallFailure{name, reason, input.missing.clone()}
		if result == 2 {
			workers << InstallFailure{member.folder, reason, input.missing.clone()}
		}
	}
	return ready, failures, workers
}

fn (mut h InstallHost) run(op InstallOperation, target string, on bool) !InstallReport {
	h.enter()!
	defer { h.leave() }
	start := h.allowed()
	if !start { return error(install_refused) }
	s := h.discover()!
	mut next, selected := h.draft(s, op, target, on)!
	full := op in [.stage, .apply]
	index := index_plugins(s.catalog)
	mut pending := map[string]string{}
	mut rebuilt := []string{}
	mut failures := []InstallFailure{}
	mut unreported := []InstallFailure{}
	for top, names in s.groups {
		stamp := s.stamp(names)
		mut changed := false
		for name in names {
			if s.members[name].observe_versions(mut next.loaded)! { changed = true }
		}
		asked := names.any(next.accepted[it] != stamp)
		action := contracts.install_action(asked, full, s.locks[top] or { true }, changed,
			next.restart[top] == stamp)
		if action == 0 {
			next.restart.delete(top)
			continue
		}
		if action == 2 {
			next.restart[top] = stamp
		} else {
			next.restart.delete(top)
		}
		if action == 3 {
			ready, refused, workers := h.prepare_group(s, names, index)!
			failures << refused
			unreported << workers
			if contracts.install_commit(action, names.len, ready.len) {
				for name in names {
					next.accepted[name] = stamp
					next.bindings[name] = ready[name]
					rebuilt << name
				}
				continue
			}
		}
		for name in names { pending[name] = if action == 2 { 'restart' } else { 'apply' } }
	}
	mut rows := []InstallStatus{}
	for state in selected {
		name := state.name
		kind := if name in pending { 'deps_changed' } else { 'ready' }
		ref := if state.on { next.bindings[name] } else { '' }
		rows << InstallStatus{name, state.on, kind, pending[name], ref}
	}
	// Re-read after callbacks. A changed install, catalog, grant or role
	// generation discards all staged bindings and first observations.
	stable := s == h.discover()!
	if !contracts.install_publish(start, h.allowed(), stable) { return error(install_refused) }
	h.state = next
	return InstallReport{rows, rebuilt, failures, InstallWorkers{ unreported: unreported }}
}

pub fn (f FolderInstalls) inspect() !InstallReport {
	mut h := f.host
	return h.run(.inspect, '', false)!
}

pub fn (f FolderInstalls) apply() !InstallReport {
	mut h := f.host
	return h.run(.apply, '', false)!
}

pub fn (f FolderInstalls) recheck(plugin string) !InstallReport {
	mut h := f.host
	return h.run(.recheck, plugin, false)!
}

pub fn (f FolderInstalls) set_enabled(plugin string, on bool) !InstallReport {
	mut h := f.host
	return h.run(.toggle, plugin, on)!
}

pub fn (f FolderInstalls) close() ! {
	mut h := f.host
	h.enter()!
	defer { h.leave() }
	h.closed = true
	h.state = InstallState{}
}
