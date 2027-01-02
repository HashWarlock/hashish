module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, registry_entries, render, sorted_keys, str_field, string_list, strings_any }
import json2
import rand

// This is an already compiled request, never a password, push value
// or plugin callback. Only these declarations are kept in Chord.
pub struct PolicyRequest {
pub:
	kind      string
	by        string
	fields    []string
	withholds []string
}

// Each field is canonical JSON. The empty string means frozen, distinct
// from a JSON empty string and JSON null. A released request is retained
// for retry, but contributes neither a gate nor an active lock.
pub struct PolicyLock {
pub:
	kind         string
	by           string
	state        string
	seed         string
	registration string
	serial       string
	attempt      string
	binding      string
	since        i64
	why          string
	fields       map[string]string
	withholds    []string
}

fn (p PolicyLock) copy_lock() PolicyLock {
	return PolicyLock{ ...p, fields: p.fields.clone(), withholds: p.withholds.clone() }
}

fn (p PolicyLock) active() bool {
	return p.state in ['applying', 'heldClosed', 'locked']
}

pub enum PolicyAction {
	seed
	bind
	read
	fail
	expire
}

pub struct PolicyStep {
pub:
	action PolicyAction
	seed   string
	values string = '{}'
	why    string
}

pub struct PolicyEffect {
pub:
	changed bool
	taken   bool = true
	kinds   []string
	things  []string
	access  []string
}

pub fn (old PolicyLock) changes(next PolicyLock) PolicyEffect {
	same := old.state == next.state && old.why == next.why
	code := contracts.policy_rejudge(old.active(), next.active(), old.seed == next.seed,
		same, next.seed != '')
	name := if next.kind == '' { old.kind } else { next.kind }
	return PolicyEffect{
		changed: old != next
		kinds:   if code >= 2 { [name] } else { []string{} }
		access:  if code == 3 { [name] } else { []string{} }
		things:  if code == 1 { [next.seed] } else { []string{} }
	}
}

const policy_locks_key = 'policyLocks'

fn policy_names(names []string) bool {
	if names.len > 64 { return false }
	for i, name in names {
		if !label(name) || name in names[..i] { return false }
	}
	return true
}

fn validate_policy_requests(row map[string]json2.Any) ! {
	if row.len !in 1 .. 513 { return error('invalid/policyLock') }
	for name, raw in row {
		if !make_kind_name(name) || workspace_maker(name) || raw !is map[string]json2.Any {
			return error('invalid/policyLock')
		}
		r := raw.as_map()
		if r.len != 3 || str_field(r, 'by') !in ['admin', 'organization', 'pi'] {
			return error('invalid/policyLock')
		}
		for key in ['fields', 'withholds'] {
			values := field(r, key)
			if values !is []json2.Any || values.as_array().any(it !is string)
				|| (key == 'fields' && values.as_array().len == 0) || !policy_names(string_list(r, key)) {
				return error('invalid/policyLock')
			}
		}
	}
}

// Replace the entire set in a single checked revision. A declaration
// never asserts that the corresponding read or conversion succeeded.
pub fn (t TestThings) install_policy_locks(requests []PolicyRequest, ctx context.Context) ! {
	if requests.len > 512 { return error('invalid/policyLock') }
	mut next := map[string]json2.Any{}
	for r in requests {
		if r.kind in next || !policy_names(r.fields) || !policy_names(r.withholds) {
			return error('invalid/policyLock')
		}
		next[r.kind] = json2.Any({
			'by':        json2.Any(r.by)
			'fields':    strings_any(r.fields)
			'withholds': strings_any(r.withholds)
		})
	}
	if next.len != 0 { validate_policy_requests(next)! }
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || d.settings.request_restore != '' { return error(unavailable) }
	mut v := d.question_snapshot()!
	if next.len == 0 {
		v.docs.delete(policy_locks_key)
	} else {
		v.docs[policy_locks_key] = json2.Any(next)
	}
	if registry_entries(v.before.docs, policy_locks_key) == next { return }
	v.advance_policy()!
	v.validate()!
	d.publish(v, ctx)!
}

// A matching declaration alone never proves the lock. Rebuild on
// registration replacement and restore, dropping any prior field values.
fn (d &PeopleDirectory) refresh_locks(anew bool, now i64) {
	mut s := d.settings
	requests := registry_entries(s.cache, policy_locks_key)
	if requests.len == 0 && s.locks.len == 0 { return }
	catalog := d.available_makers()
	mut next := map[string]PolicyLock{}
	for kind, raw in requests {
		row := raw.as_map()
		reg := d.registration(kind, catalog)
		if reg == '' { continue }
		old := s.locks[kind]
		fields := string_list(row, 'fields')
		ticks := string_list(row, 'withholds')
		by := str_field(row, 'by')
		if !anew && old.registration == reg && old.by == by && old.fields.keys() == fields && old.withholds == ticks {
			next[kind] = old
			continue
		}
		mut frozen := map[string]string{}
		for key in fields { frozen[key] = '' }
		// Reuse a known seed only when the restored directory still
		// contains that exact item. A new store starts unbound.
		seed := if d.config.radius && kind == radius_account {
			str_field(registry_entries(s.cache, radius_key), 'account')
		} else if old.seed != '' && str_field(registry_entries(s.cache, 'thing/' + old.seed), 'kind') == kind {
			old.seed
		} else {
			''
		}
		next[kind] = PolicyLock{
			kind:         kind
			by:           by
			registration: reg
			serial:       rand.uuid_v4()
			attempt:      rand.uuid_v4()
			binding:      rand.uuid_v4()
			state:        'applying'
			fields:       frozen
			withholds:    ticks
			since:        now
			seed:         seed
		}
	}
	if s.locks != next {
		s.locks = next.move()
		d.lock_changed()
	}
}

fn (d &PeopleDirectory) lock_changed() {
	mut settings := d.settings
	settings.generation++
	d.schedule_radius()
	mut pulse := d.host.policies
	pulse.signal()
	for _, r in d.observers.readers {
		if r.source in ['things', 'share', 'picker', 'children', 'selection', 'move'] { r.signal() }
	}
}

// Resolve exactly one bind, read, failure or deadline. A stale attempt
// cannot promote a read or fail a later attempt even at the same instant.
fn (p PolicyLock) transition(ticket PolicyLock, step PolicyStep, values map[string]string, now i64) (PolicyLock, bool) {
	current := p.serial != '' && p.serial == ticket.serial && p.registration == ticket.registration
	same := p.attempt == ticket.attempt
	if !current || p.state == 'locked' { return p, true }
	applying := p.state == 'applying'
	if step.action == .expire && !contracts.policy_deadline(current, applying, same, p.since == ticket.since) {
		return p, true
	}
	if !same || (step.action != .expire && p.binding != ticket.binding) {
		return p, step.action != .read
	}
	if step.action == .seed {
		if p.seed != '' || !p.active() { return p, true }
		return PolicyLock{ ...p, seed: step.seed, binding: rand.uuid_v4() }, true
	}
	mut fields := p.fields.clone()
	if step.action == .bind {
		for key, _ in p.fields { fields[key] = values[key] }
		if applying && p.seed == step.seed && fields == p.fields { return p, true }
		return PolicyLock{
			...p
			seed:    step.seed
			fields:  fields
			state:   'applying'
			attempt: if applying { p.attempt } else { rand.uuid_v4() }
			binding: rand.uuid_v4()
			why:     ''
			since:   if applying { p.since } else { now }
		}, true
	}
	mut matches := p.seed != ''
	for key, value in p.fields {
		if value != '' && value != values[key] { matches = false }
		if value == '' { fields[key] = values[key] }
	}
	read := step.action == .read
	match contracts.policy_settle(current, false, applying, p.active(), read, matches, p.by == 'pi') {
		1 { return p, false }
		2 { return PolicyLock{ ...p, state: 'locked', since: 0, fields: fields }, true }
		3 {
			for key, _ in p.fields { fields[key] = '' }
			return PolicyLock{ ...p, state: 'released', binding: rand.uuid_v4(), since: 0, fields: fields, seed: '', why: '' }, true
		}
		4 {
			why := if read { 'policyLockNotHeld' } else { step.why }
			if p.state == 'heldClosed' && p.why == why { return p, true }
			return PolicyLock{ ...p, state: 'heldClosed', binding: rand.uuid_v4(), since: 0, why: why }, true
		}
		else { return p, true }
	}
}

pub fn (t TestThings) step_policy_lock(ticket PolicyLock, step PolicyStep, ctx context.Context) !PolicyEffect {
	needs_seed := step.action in [.bind, .seed]
	needs_reason := step.action in [.fail, .expire]
	if (needs_seed && !item_id(step.seed)) || (!needs_seed && step.seed != '')
		|| (needs_reason && !label(step.why)) || (!needs_reason && step.why != '')
		|| step.values.len > 65536 || (step.action !in [.bind, .read] && step.values != '{}') {
		return error('invalid/policyStep')
	}
	raw := thing_args(step.values)!
	if raw.len > 64 { return error('invalid/policyStep') }
	mut values := map[string]string{}
	for key in sorted_keys(raw.keys()) {
		if !label(key) { return error('invalid/policyStep') }
		values[key] = render(field(raw, key), .canonical)
	}
	d := t.service.directory or { return error(unavailable) }
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut s := d.settings
	if !d.delivery_live(ctx) || s.request_restore != '' { return error(unavailable) }
	old := s.locks[ticket.kind] or { return PolicyEffect{} }
	if needs_seed || step.action == .read {
		view := d.question_snapshot()!
		if view.before.revision != s.head { return error(unavailable) }
		id := if needs_seed { step.seed } else { old.seed }
		if d.config.radius && ticket.kind == radius_account && step.action == .read {
			row := view.row(radius_key)!
			for name in ['tools', 'models'] {
				actual := field(row, name).bool().str()
				if name in values && values[name] != actual { return error('invalid/policyStep') }
				values[name] = actual
			}
		}
		if id != '' && (!item_id(id) || view.row_kind(id) != ticket.kind) {
			return error('invalid/policyStep')
		}
	}
	now := d.config.clock()!
	next, taken := old.transition(ticket, step, values, now)
	effect := old.changes(next)
	if effect.changed {
		if !d.delivery_live(ctx) { return error(unavailable) }
		mut updated := s.locks.clone()
		updated[ticket.kind] = next
		s.locks = updated.move()
		d.lock_changed()
	}
	return PolicyEffect{ ...effect, taken: taken }
}
