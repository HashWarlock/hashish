module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, registry_entries, str_field }
import json2

// Local test-server adapter. The real access credential never enters
// the directory. A connection is a trusted observation for this host.
const radius_key = 'radiusSwitches'
const radius_account = 'pi.radius.account'
const radius_targets = [
	PolicyKeep{'pi.mcp.server', 'pi.radius.mcp', PolicySwitch{radius_account, 'tools'}},
	PolicyKeep{'pi.radius.models', 'models', PolicySwitch{radius_account, 'models'}},
]

pub struct RadiusStatus {
pub:
	failure string
	account string
	thing   string
	on      bool
	placed  bool
	exists  bool
	open    bool
	usable  bool
	url     string
}

struct RadiusIntent {
	actor     Actor
	delegated bool
	name      string
	seed      string
	from      bool
	to        bool
}

fn radius_target(name string) !PolicyKeep {
	for target in radius_targets {
		if target.control.field == name { return target }
	}
	return error('invalid/radiusSwitch')
}

fn (v &PeopleView) radius_id(target PolicyKeep) string {
	root := if v.root_uuid() == '' {
		str_field(registry_entries(v.docs, 'machine'), 'person')
	} else {
		v.root_uuid()
	}
	return thing_id_for(root, target.kind, target.key) or { return '' }
}

fn (mut v PeopleView) install_radius() ! {
	id := v.new_id()!
	v.docs['thing/' + id] = json2.Any({
		'thing':     json2.Any(id)
		'workspace': v.config.pi
		'kind':      radius_account
		'name':      'Radius'
		'by':        json2.Any({
			'kind':   json2.Any('plugin')
			'plugin': 'pi.radius'
		})
		'madeAt':    v.now
		'fixed':     true
	})
	v.docs[radius_key] = json2.Any({
		'account':    json2.Any(id)
		'tools':      true
		'models':     true
		'toolsMade':  false
		'modelsMade': false
	})
}

fn (v &PeopleView) validate_radius(row map[string]json2.Any) ! {
	if row.len != 5 || v.row_kind(str_field(row, 'account')) != radius_account {
		return error(unavailable)
	}
	for t in radius_targets {
		name := t.control.field
		if field(row, name) !is bool || field(row, name + 'Made') !is bool {
			return error(unavailable)
		}
		id := v.radius_id(t)
		if !derived_thing(id) { return error(unavailable) }
		if item := v.docs['thing/' + id] {
			record := item.as_map()
			if str_field(record, 'kind') != t.kind || str_field(field(record, 'by').as_map(), 'plugin') != 'pi.radius'
				|| field(record, 'retire') != json2.Any(false) {
				return error(unavailable)
			}
		}
	}
}

fn (d &PeopleDirectory) radius_boundary(docs map[string]json2.Any, q RadiusIntent, ctx context.Context) ! {
	now := registry_entries(docs, radius_key)
	valid := d.config.radius && q.seed != '' && q.seed == str_field(now, 'account')
		&& d.settings.request_restore == '' && d.delivery_live(ctx) && field(now, q.name) == json2.Any(q.from)
	approved := d.host.allows_hooks('pi.radius') && (q.name != 'tools' || d.host.allows_hooks('pi.mcp'))
	owner := field(registry_entries(docs, 'person/' + q.actor.id), 'owner') == json2.Any(true)
	if !contracts.radius_authority(approved, valid, d.host.signed_person(q.actor), owner, q.delegated, thing_cancelled(ctx)) {
		return error(unavailable)
	}
	d.settings.locks[radius_account].check_change(q.seed, PolicyChange{q.name, q.from.str(), q.to.str()})!
}

fn (v &PeopleView) radius_status(target PolicyKeep, gateway string) !RadiusStatus {
	row := v.row(radius_key)!
	id := v.radius_id(target)
	name := target.control.field
	on := field(row, name).bool()
	placed := field(row, name + 'Made').bool()
	exists := 'thing/' + id in v.docs
	p := v.locks[radius_account]
	open := contracts.policy_effects_open(true, v.config.radius, p.state in ['applying', 'heldClosed'])
	usable := open && on && gateway != ''
	return RadiusStatus{
		account: str_field(row, 'account')
		thing:   id
		on:      on
		placed:  placed
		exists:  exists
		open:    open
		usable:  usable
		url:     if name == 'tools' && usable { gateway + '/mcp' } else { '' }
	}
}

fn (mut v PeopleView) make_radius_item(t PolicyKeep, id string, gateway string) ! {
	if !derived_thing(id) || gateway == '' || v.known(id) || make_pending_prefix + id in v.docs {
		return error(unavailable)
	}
	if v.item_home(id) != '' {
		if !v.live_place(v.item_home(id)) { return error('invalid/keptArchived') }
		return
	}
	tools := t.control.field == 'tools'
	v.allow_run(t.kind, if tools { gateway + '/mcp' } else { '' }, true)!
	v.docs['thing/' + id] = json2.Any({
		'thing':     json2.Any(id)
		'workspace': v.config.pi
		'kind':      t.kind
		'name':      if tools { 'radius' } else { 'Radius' }
		'by':        json2.Any({
			'kind':   json2.Any('plugin')
			'plugin': 'pi.radius'
		})
		'madeAt':    v.now
		'retire':    false
	})
}

// Chord commits the target and its ownership bit in the same revision.
// A lost deletion notification is reconciled by checking the actual home.
// A refused archive removal restores the switch unless a lock forbids it.
fn (mut v PeopleView) follow_radius(t PolicyKeep, gateway string, mut state map[string]json2.Any) !string {
	name := t.control.field
	made := name + 'Made'
	id := v.radius_id(t)
	entry := v.locks[radius_account]
	open := contracts.policy_effects_open(true, v.config.radius, entry.state in [
		'applying',
		'heldClosed',
	])
	for _ in 0 .. 2 {
		on := field(state, name).bool()
		home := v.item_home(id)
		kept_now := v.protects_thing(id)
		action := contracts.radius_follow(open, on, gateway != '', field(state, made).bool(), home != '', !v.live_place(home), kept_now)
		match action {
			1 {
				v.make_radius_item(t, id, gateway) or { return err.msg() }
				state[made] = true
			}
			2 {
				v.check_removal(id)!
				v.erase_item(id)!
				state[made] = false
			}
			3 {
				entry.check_change(str_field(state, 'account'), PolicyChange{name, 'false', 'true'}) or {
					if kept_now { return 'forbidden/policyKept' }
					return 'invalid/keptArchived'
				}
				state[name] = true
				if kept_now { return 'forbidden/policyKept' }
				return 'invalid/keptArchived'
			}
			4 {
				state[made] = false
				state[name] = false
			}
			5 {
				state[made] = false
				continue
			}
			else {}
		}
		break
	}
	return ''
}

enum RadiusOperation {
	inspect
	pass
	write
	save
}

// Only this directory can decide an owner write. The signed caller cannot
// supply a seed, desired target, origin, plugin identity or delegated flag.
fn (d &PeopleDirectory) radius_turn(name string, operation RadiusOperation, on bool, who Actor, ctx context.Context) !RadiusStatus {
	target := radius_target(name)!
	mut host := d.host
	host.enter()!
	defer { host.work.done() }
	d.gate.lock()
	defer { d.gate.unlock() }
	if !d.delivery_live(ctx) || !d.config.radius || d.settings.request_restore != '' {
		return error(unavailable)
	}
	mut v := d.question_snapshot()!
	if v.before.revision != d.settings.head { return error(unavailable) }
	gateway := d.settings.radius_gateway
	prior_status := v.radius_status(target, gateway)!
	writing := operation in [.write, .save]
	q := RadiusIntent{
		actor:     who
		delegated: operation != .save
		seed:      prior_status.account
		name:      name
		from:      prior_status.on
		to:        if writing { on } else { prior_status.on }
	}
	d.radius_boundary(v.before.docs, q, ctx)!
	if operation == .inspect {
		return RadiusStatus{ ...prior_status, failure: d.settings.radius_failures[name] }
	}
	mut state := v.row(radius_key)!.clone()
	if writing { state[name] = on }
	mut failure := ''
	if operation != .write { failure = v.follow_radius(target, gateway, mut state)! }
	final := RadiusIntent{ ...q, to: field(state, name).bool() }
	d.radius_boundary(v.before.docs, final, ctx)!
	v.radius_intent = final
	v.docs[radius_key] = json2.Any(state)
	v.validate()!
	d.publish(v, ctx)!
	mut settings := d.settings
	if failure != '' {
		settings.radius_failures[name] = radius_failure(failure)
		return error(failure)
	}
	if operation == .write {
		// A repeated push must retry an earlier failed pass even
		// when Chord correctly suppresses a no-op publication.
		d.schedule_radius()
	} else {
		settings.radius_failures.delete(name)
	}
	return v.radius_status(target, gateway)!
}

// An empty gateway signs out. Sign-out immediately disables the source
// but leaves the owner's rows and preferences available for the next login.
pub fn (t TestThings) radius_access(gateway string, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	if gateway != '' {
		run_url(gateway)!
		if !gateway.starts_with('https://') { return error('invalid/url') }
		run_url(gateway.trim_right('/') + '/mcp')!
	}
	d.gate.lock()
	if !d.config.radius || !d.delivery_live(ctx) || d.settings.request_restore != ''
		|| (gateway != '' && !d.host.allows_hooks('pi.radius')) {
		d.gate.unlock()
		return error(unavailable)
	}
	mut settings := d.settings
	settings.radius_gateway = gateway.trim_right('/')
	d.gate.unlock()
	t.follow_radius(ctx)!
}

pub fn (t TestThings) follow_radius(ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	mut failed := ''
	for target in radius_targets {
		d.radius_turn(target.control.field, .pass, false, Actor{}, ctx) or {
			if failed == '' { failed = err.msg() }
			continue
		}
	}
	if failed != '' { return error(failed) }
}

pub fn (t TestThings) radius_status(name string, ctx context.Context) !RadiusStatus {
	d := t.service.directory or { return error(unavailable) }
	return d.radius_turn(name, .inspect, false, Actor{}, ctx)!
}

pub fn (t TestThings) write_radius_switch(name string, on bool, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	d.radius_turn(name, .write, on, Actor{}, ctx)!
}

pub fn (t TestThings) set_radius(header string, name string, on bool, ctx context.Context) ! {
	d := t.service.directory or { return error(unavailable) }
	who := t.people_identity(header)!
	d.radius_turn(name, .save, on, who, ctx)!
}
