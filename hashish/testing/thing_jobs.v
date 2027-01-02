module testing

// An opt-in host for pi.things.retire. Only the trusted test server binds
// code. Durable data identifies a target, never an executable or a path.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model { digest, encode, str_field }
import json2
import rand
import sync

const retire_definition = '{"name":"pi.things.retire","version":1,"concurrency":64,
	"args":{"type":"object","properties":{"owner":{"type":"string"},"kind":{"type":"string"},
	"thing":{"type":"string"},"owners":{"type":"array","items":{"type":"string"}},"crashedIn":{"type":"string"}},
	"required":["owner","kind","thing","owners"],"additionalProperties":false},
	"result":{"type":"boolean"},"persist":{"resume":"rerun"},
	"state":{"name":"job-retry","version":1,"persist":true,"initial":{"attempts":0,"passed":false},
	"schema":{"type":"object","properties":{"attempts":{"type":"integer"},"passed":{"type":"boolean"}},
	"required":["attempts","passed"],"additionalProperties":false}}}'

pub struct ThingTask {
pub:
	id       string
	owner    string
	kind     string
	thing    string
	attempts int
	cleanup  bool
}

// Keep the same value to republish an unchanged contribution. A fresh
// hook is new code even when it is provided by the same plugin.
@[noinit]
pub struct ThingHook {
	id   string
	kind string
	run  fn (ThingTask) ! @[required]
}

pub fn thing_hook(kind string, run fn (ThingTask) !) !ThingHook {
	if !label(kind) { return error(unavailable) }
	return ThingHook{rand.uuid_v4(), kind, run}
}

// A cleanup belongs to its plugin and runs after the kind's deletion hook.
pub fn thing_cleanup(run fn (ThingTask) !) ThingHook {
	return ThingHook{rand.uuid_v4(), '', run}
}

@[params]
pub struct ThingRecords {
pub:
	owners []string
}

pub struct ThingJobReport {
pub:
	kind     string
	id       string
	attempts int
}

@[noinit]
pub struct ThingJobs {
	state &ThingQueue
}

@[heap]
struct ThingQueue {
	host &Instance
	gate &sync.Mutex = sync.new_mutex()
mut:
	ledger  durable.JobHost @[required]
	closed  bool
	epoch   int = 1
	now     i64
	edits   map[string]int
	hooks   map[string]ThingHook
	making  map[string]string
	waiting []&Retirement
	events  []ThingJobReport
}

fn retire_store(s &Instance) !durable.JobHost {
	if !s.tree.intact() { return error(unavailable) }
	return durable.open_job(s.tree.dirs.state, 'pi.things.store', retire_definition) or {
		return error(unavailable)
	}
}

fn (s &Instance) allows_hooks(owner string) bool {
	mut found := false
	mut store := false
	if !s.live() || s.plan.tier != 3 { return false }
	for plugin in s.plan.plugins {
		if plugin.name != owner && plugin.name != 'pi.things' { continue }
		if plugin.compiled_server != none {
			slot := s.command_slot(plugin.name) or { return false }
			if !slot.permits_hooks() || !s.live() { return false }
		} else if check := plugin.approved {
			if !check() { return false }
		}
		if plugin.name == owner { found = true }
		if plugin.name == 'pi.things' { store = true }
	}
	return found && store && s.live()
}

// Hosts reopened by restart have a new incarnation and a new registration
// table. Only the private database is handed over.
pub fn (h Host) thing_jobs() !ThingJobs {
	mut s := h.instance
	if !s.allows_hooks('pi.things') { return error(unavailable) }
	s.enter()!
	defer { s.work.done() }
	s.binding.lock()
	defer { s.binding.unlock() }
	if !s.live() { return error(unavailable) }
	if jobs := s.retirements { return jobs }
	jobs := ThingJobs{&ThingQueue{ host: s, ledger: retire_store(s)! }}
	s.retirements = jobs
	return jobs
}

fn (q &ThingQueue) live() bool {
	return !q.closed && q.host.live() && q.host.tree.intact()
}

fn (j ThingJobs) shutdown(crash bool) ! {
	mut q := j.state
	q.gate.lock()
	defer { q.gate.unlock() }
	if q.closed { return }
	q.closed = true
	q.clear_pending()
	q.making.clear()
	q.hooks.clear()
	if crash || !q.host.tree.intact() {
		durable.interrupt_job_host(q.ledger)
		if !crash { return error(failed_stop) }
		return
	}
	q.ledger.close()!
}

// Reopening the store in this process is different from a process restart.
// Code registrations survive. Successful passage through a gate is durable.
pub fn (j ThingJobs) reload_store() ! {
	mut q := j.state
	if !q.host.allows_hooks('pi.things') { return error(unavailable) }
	q.gate.lock()
	defer { q.gate.unlock() }
	if !q.live() || q.epoch >= max_int { return error(unavailable) }
	q.collect_interruptions()!
	q.closed = true
	q.clear_pending()
	q.making.clear()
	q.ledger.close() or { return error(unavailable) }
	q.ledger = retire_store(q.host)!
	q.epoch++
	q.closed = false
}

// Only replace this owner's contribution after the complete candidate
// succeeds. A failing factory, duplicate kind or stale revision leaves all
// the old hooks in place. No callback runs under the queue lock.
pub fn (j ThingJobs) reload(owner string, expected int, build fn () ![]ThingHook) !int {
	mut q := j.state
	if !q.host.allows_hooks(owner) { return error(unavailable) }
	q.gate.lock()
	ready := contracts.thing_hook_edit(q.live(), true, expected, q.edits[owner], true) > 0
	q.gate.unlock()
	if !ready { return error(unavailable) }
	items := build() or { return error(unavailable) }
	if items.len > 64 { return error(unavailable) }
	mut next := map[string]ThingHook{}
	prefix := owner + '/'
	for hook in items {
		key := prefix + hook.kind
		if (hook.kind != '' && !label(hook.kind)) || hook.id == '' || key in next {
			return error(unavailable)
		}
		next[key] = hook
	}
	allowed := q.host.allows_hooks(owner)
	q.gate.lock()
	defer { q.gate.unlock() }
	revision := contracts.thing_hook_edit(q.live(), allowed, expected, q.edits[owner], true)
	if revision == 0 { return error(unavailable) }
	for key in q.hooks.keys() {
		if key.starts_with(prefix) { q.hooks.delete(key) }
	}
	for key, hook in next { q.hooks[key] = hook }
	q.edits[owner] = revision
	return revision
}

fn record_list(owners []string) bool {
	if owners.len > 32 { return false }
	for i, name in owners {
		if !label(name) || name in owners[..i] { return false }
	}
	return true
}

// A repeated request for one target reuses its unsettled run.
pub fn (j ThingJobs) retire(owner string, kind string, thing string, records ThingRecords) !string {
	mut q := j.state
	if !label(kind) || !thing_text(thing) || !q.host.allows_hooks(owner) {
		return error(unavailable)
	}
	if !record_list(records.owners) { return error(unavailable) }
	for name in records.owners {
		if !q.host.allows_hooks(name) { return error(unavailable) }
	}
	args := json2.Any({
		'owners': json2.Any(records.owners.map(json2.Any(it)))
		'owner':  json2.Any(owner)
		'kind':   kind
		'thing':  thing
	})
	q.gate.lock()
	defer { q.gate.unlock() }
	if !q.live() { return error(unavailable) }
	run := q.ledger.start(encode(args), digest(json2.Any(thing))) or { return error(unavailable) }
	return run.id
}

pub fn (j ThingJobs) runs() !int {
	q := j.state
	q.gate.lock()
	defer { q.gate.unlock() }
	if !q.live() { return error(unavailable) }
	stats := q.ledger.metrics()!
	return stats.active + stats.blocked
}

// Advance only the fixture's monotone retry clock. The host never sleeps.
pub fn (j ThingJobs) advance(milliseconds int) ! {
	mut q := j.state
	q.gate.lock()
	defer { q.gate.unlock() }
	next := contracts.thing_retry_time(q.now, milliseconds)
	if !q.live() || next < 0 { return error(unavailable) }
	q.now = next
}

fn (mut q ThingQueue) report(kind string, id string, count int) {
	if q.events.len < 256 { q.events << ThingJobReport{kind, id, count} }
}

fn (mut q ThingQueue) collect_interruptions() ! {
	for event in q.ledger.reports()! {
		row := event.as_map()
		if str_field(row, 'kind') == 'job_interrupted' {
			q.report('job_interrupted', str_field(row, 'id'), 5)
		}
	}
}

pub fn (j ThingJobs) reports() ![]ThingJobReport {
	mut q := j.state
	q.gate.lock()
	defer { q.gate.unlock() }
	if !q.live() { return error(unavailable) }
	q.collect_interruptions()!
	events := q.events.clone()
	q.events.clear()
	return events
}
