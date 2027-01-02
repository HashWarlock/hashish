module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import json2
import os
import sync

const deployment_stages = ['server', 'workers', 'web']

struct DeploymentHost {
	kind        string
	session     string
	incarnation i64
mut:
	running map[string]DeploymentArtifact
	failed  []FailedPlugin
}

@[heap]
struct DeploymentState {
	root      string
	scope     string
	principal string
	grant     i64
	owner     fn () i64           @[required]
	mount     fn (string) !string @[required]
	gate      &sync.Mutex = sync.new_mutex()
mut:
	journal     DeploymentJournal
	last        string
	closed      bool
	saved       DeploymentPlan
	sent        DeploymentPlan
	next        DeploymentPlan
	worker_plan DeploymentPlan
	revision    int = 1
	select_only string
	stage       int
	steps       []json2.Any
	retry       map[string]bool
	faults      PluginFailures = plugin_failures()
	server      DeploymentHost = DeploymentHost{ kind: 'server' }
	web         DeploymentHost = DeploymentHost{ kind: 'web' }
	workers     map[string]DeploymentHost
	pages       []&ProductMount
	sequence    i64
	terms       map[string]i64
	notified    map[string]i64
}

@[noinit]
pub struct PluginDeployment {
	state &DeploymentState
}

// A single base owns this private product root. Opening a successor fences
// the previous base. Both callbacks are trusted, synchronous and non-reentrant.
// The runtime must verify the term, grant and approved bytes at activation.
pub fn plugin_deployment(root string, product string, principal string, owner fn () i64, mount fn (string) !string, saved string) !PluginDeployment {
	grant := owner()
	if !os.is_abs_path(root) || os.norm_path(root) != root || os.is_link(root) || !os.is_dir(root) || !roomfs.valid_product(product) || !model.valid_principal(principal) || grant < 1 {
		return error(owner_forbidden)
	}
	plan := deployment_plan(saved)!
	mut s := &DeploymentState{ root: root, scope: model.sha('deployment\x00' + product), principal: principal, grant: grant, owner: owner, mount: mount, saved: plan, sent: plan, worker_plan: plan }
	s.journal = s.persist(true, false, 0, '') or { return error(owner_unavailable) }
	s.last = s.journal.record
	s.boot_server() or { return error(owner_unavailable) }
	return PluginDeployment{s}
}

fn (s &DeploymentState) granted() bool {
	return !s.closed && s.grant > 0 && s.owner() == s.grant
}

pub fn (h PluginDeployment) close() {
	mut s := h.state
	s.gate.lock()
	s.closed = true
	pages := s.pages.clone()
	s.pages.clear()
	s.gate.unlock()
	for mount in pages { ProductPage{mount}.close() }
}

fn (mut s DeploymentState) advance() ! {
	if !s.granted() || s.revision >= 2147483647 {
		s.closed = true
		return error(owner_unavailable)
	}
	s.revision++
}

// An edit during apply affects the next preview, never the frozen target.
pub fn (h PluginDeployment) inspect(saved string) !int {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	plan := deployment_plan(saved)!
	if plan.digest != s.saved.digest {
		s.advance()!
		s.saved = plan
	}
	return s.revision
}

pub fn (h PluginDeployment) begin(expected int, plugin string, root string) !int {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	ticket := contracts.deployment_claim(s.granted(), s.stage != 0, s.revision, expected, s.journal.seq)
	if ticket <= 0 || (plugin == '') != (root == '') { return error(owner_invalid) }
	mut target := s.saved
	if plugin != '' {
		before := s.sent.items[plugin] or { return error(owner_invalid) }
		after := s.saved.items[plugin] or { return error(owner_invalid) }
		if !contracts.deployment_recheck(s.granted(), before.refused, !after.refused, root == before.root && root == after.root, before.base || after.base) {
			return error(owner_invalid)
		}
		target = s.sent.repair(plugin, after)!
	}
	interrupted := model.encode({
		'seq':     json2.Any(ticket)
		'steps':   []json2.Any{}
		'stopped': json2.Any({
			'step':  json2.Any('deployment')
			'lines': model.strings_any(['Interrupted before confirmation. Inspect the active hosts.'])
		})
	})
	s.journal = s.persist(false, false, ticket, interrupted) or {
		s.closed = true
		return error(owner_unavailable)
	}
	s.stage = 1
	s.select_only = plugin
	s.next = target
	s.steps.clear()
	s.advance()!
	return ticket
}

// The host releases the gate between stages. A new worker starts on the
// last worker publication, even when the server step has already finished.
pub fn (h PluginDeployment) step(ticket int, stage string) ! {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	next := contracts.deployment_step(s.granted(), ticket, s.journal.seq, s.stage, deployment_stages.index(stage) + 1)
	if next < 0 { return error(owner_invalid) }
	s.publish_stage(stage, next) or {
		s.closed = true
		return error(owner_unavailable)
	}
	s.advance()!
}

fn (mut s DeploymentState) publish_stage(stage string, next int) ! {
	rows := s.deliver_stage(stage)!
	s.steps << json2.Any({
		'name':  json2.Any(stage)
		'hosts': rows
	})
	if next < 4 {
		s.stage = next
		return
	}
	record := model.encode({
		'seq':   json2.Any(s.journal.seq)
		'steps': s.steps
	})
	s.journal = s.persist(false, true, s.journal.seq, record)!
	s.last = s.journal.record
	s.sent = s.next
	s.next = DeploymentPlan{}
	s.select_only = ''
	s.stage = 0
}

pub fn (h PluginDeployment) apply(expected int, plugin string, root string) !int {
	ticket := h.begin(expected, plugin, root)!
	for name in deployment_stages { h.step(ticket, name)! }
	return ticket
}

pub fn (h PluginDeployment) snapshot() !string {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	return s.snapshot()!
}

pub fn (h PluginDeployment) owner_panel() !OwnerPanel {
	s := h.state
	return owner_panel(s.root, s.principal, fn [h] () i64 {
		mut d := h.state
		d.gate.lock()
		defer { d.gate.unlock() }
		d.current() or { return 0 }
		return d.grant
	}, fn [h] (op string, payload string, issued i64) !string {
		if issued != h.state.grant { return error(owner_forbidden) }
		match op {
			'snapshot' { return h.snapshot()! }
			'recordBases' { return '{}' }
			'apply', 'recheck' {
				q := source_body(payload)!
				rev := source_value(q, 'revision')
				if !source_uint(rev) || rev.i64() > 2147483647 { return error(owner_invalid) }
				ticket := h.apply(rev.int(), source_text(q, 'plugin'), source_text(q, 'root'))!
				return model.encode({
					'seq': json2.Any(ticket)
				})
			}
			else { return error(owner_invalid) }
		}
	})!
}
