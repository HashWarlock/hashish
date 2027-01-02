module testing

import context
import hashish.internal.model { field, registry_entries, render }
import json2
import sync

// Read-only registry for the trusted server fixture. A handle follows a
// directory rebind on this host without starting the store or retaining it.
@[noinit]
pub struct PolicySnapshots {
	host &Instance
}

pub struct PolicyNow {
pub:
	installed  bool
	generation int
	limits     map[string]MakeRestriction
	urls       map[string]string
	gates      map[string]PolicyLock
	locked     map[string]PolicyLock
	released   map[string]PolicyLock
	keeps      map[string]PolicySwitch
	registered map[string]bool
}

@[heap]
struct PolicyPulse {
	gate &sync.Mutex = sync.new_mutex()
mut:
	event chan bool = chan bool{}
}

fn (p &PolicyPulse) subscribe() chan bool {
	p.gate.lock()
	defer { p.gate.unlock() }
	return p.event
}

fn (mut p PolicyPulse) signal() {
	p.gate.lock()
	defer { p.gate.unlock() }
	p.event.close()
	p.event = chan bool{}
}

pub fn (h Host) policy_snapshots(ctx context.Context) !PolicySnapshots {
	s := h.instance
	if thing_cancelled(ctx) || s.plan.tier != 3 || !s.live() || !s.tree.intact()
		|| !s.plan.plugins.any(it.name == 'pi.things' && it.people != none) {
		return error(unavailable)
	}
	return PolicySnapshots{s}
}

// A process or store replacement has distinct registration identities
// even when its first catalog contains exactly the same names.
fn (d &PeopleDirectory) registration(kind string, catalog MakeCatalog) string {
	if kind in ['test.board', 'test.guard'] && d.settings.boards_absent { return '' }
	if entry := catalog.kinds[kind] {
		return d.store_id + '/' + kind + '/' + entry.registration.str()
	}
	if (d.config.radius && kind == radius_account) || kind in make_options || (d.config.making_rules && kind in making_items) || kind == 'test.guard' {
		return d.store_id + '/builtin/' + kind + '/' + d.settings.kind_versions[kind].str()
	}
	return ''
}

const policy_version_key = 'policyGeneration'

fn policy_version(docs map[string]json2.Any) int {
	if policy_version_key !in docs { return 1 }
	return field(registry_entries(docs, policy_version_key), 'generation').int()
}

fn (mut v PeopleView) advance_policy() ! {
	version := policy_version(v.before.docs)
	if version < 1 || version >= max_int { return error(unavailable) }
	v.docs[policy_version_key] = json2.Any({
		'generation': json2.Any(version + 1)
	})
}

pub fn (r PolicySnapshots) read(ctx context.Context) !PolicyNow {
	mut s := r.host
	s.enter()!
	defer { s.work.done() }
	s.binding.lock()
	defer { s.binding.unlock() }
	if !s.live() || !s.tree.intact() || thing_cancelled(ctx) { return error(unavailable) }
	bound := s.things or { return PolicyNow{} }
	d := bound.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) { return error(unavailable) }
	v := d.question_snapshot()!
	if v.before.revision != d.settings.head { return error(unavailable) }
	mut limits := map[string]MakeRestriction{}
	mut urls := map[string]string{}
	mut gates := map[string]PolicyLock{}
	mut locked := map[string]PolicyLock{}
	mut released := map[string]PolicyLock{}
	for name, _ in registry_entries(v.docs, make_limits_key) {
		limit := v.compiled_limit(name)
		limits[name] = MakeRestriction{
			kind:    name
			invalid: if limit.code == 1 { limit.by } else { '' }
			blocked: if limit.code == 2 { limit.by } else { '' }
			listed:  if limit.code == 3 { limit.by } else { '' }
			locked:  if limit.code == 4 { limit.by } else { '' }
		}
	}
	for name, url in registry_entries(v.docs, run_rules_key) {
		urls[name] = render(url, .canonical)
	}
	for name, p in d.settings.locks {
		match p.state {
			'locked' { locked[name] = p.copy_lock() }
			'released' { released[name] = p.copy_lock() }
			else { gates[name] = p.copy_lock() }
		}
	}
	if !d.delivery_live(ctx) { return error(unavailable) }
	return PolicyNow{true, policy_version(v.docs), limits, urls, gates, locked, released, v.policy_keeps(), d.policy_kinds()}
}

// Subscribe before sampling to avoid missed installs. User predicates
// run outside the binding and directory locks. Sleeping holds no lease.
pub fn (r PolicySnapshots) until(accept fn (PolicyNow) bool, ctx context.Context) !PolicyNow {
	mut current := ctx
	cancelled := current.done()
	for {
		signal := r.host.policies.subscribe()
		now := r.read(current)!
		if accept(now) {
			if thing_cancelled(current) || !r.host.live() { return error(unavailable) }
			return now
		}
		select {
			_ := <-signal {
			}
			_ := <-cancelled {
				return error(unavailable)
			}
		}
	}
}

// Access is checked separately from tick lookup. A pending gate
// suppresses the row. Only a verified lock removes individual ticks.
fn (v &PeopleView) lock_block(kind string, id string) string {
	p := v.locks[kind] or { return '' }
	if !p.active() { return '' }
	if p.seed == '' { return 'applying' }
	if p.seed != id { return 'locked' }
	if p.state == 'heldClosed' { return 'unapplied' }
	if p.state == 'applying' { return 'applying' }
	return ''
}

fn (v &PeopleView) policy_ticks(kind string, rank int, worker bool) ([]string, bool) {
	ticks, known := item_ticks(kind, rank, worker)
	if p := v.locks[kind] {
		if p.state == 'locked' { return ticks.filter(it !in p.withholds), known }
	}
	return ticks, known
}
