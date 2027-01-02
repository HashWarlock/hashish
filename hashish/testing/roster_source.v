module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2
import rand
import strings

// A trusted plugin's logical coordinates. No issuer secret, bearer or
// account credential belongs in this directory.
pub struct RosterScope {
pub:
	plugin   string
	provider string
	scope    string
}

pub struct RosterPerson {
pub:
	subject string
	name    string
	person  string
}

pub struct Enrolled {
pub:
	subject string
	person  string
}

pub struct RosterGroup {
pub:
	subject string
	name    string
	members []string
}

@[noinit]
pub struct TestRoster {
	things     TestThings
	source     RosterScope
	generation string
}

struct RosterRegistration {
	generation string
	synced     bool
	verified   bool
}

// This registry lives for one binding only. The directory lock serializes
// its replacement with reads and writes to the matching Chord snapshot.
@[heap]
struct RosterRegistry {
mut:
	closed  bool
	entries map[string]RosterRegistration
}

const group_roster_prefix = 'synced-groups/'

fn roster_component(text string) !string {
	if !thing_text(text) { return error(unavailable) }
	mut out := strings.new_builder(text.len)
	for ch in text {
		if ch.is_alnum() || ch in [33, 39, 40, 41, 42, 45, 46, 95, 126] {
			out.write_u8(ch)
		} else {
			out.write_u8(37)
			out.write_string(ch.hex().to_upper())
		}
	}
	return out.str()
}

fn (s RosterScope) key() !string {
	if !label(s.plugin) || s.plugin.contains(':') { return error(unavailable) }
	name := group_roster_prefix + roster_component(s.plugin)! + '/' + roster_component(s.provider)! + '/' + roster_component(s.scope)!
	if name.len > 430 { return error(unavailable) }
	return name
}

pub fn (s RosterScope) group_id(subject string) !string {
	id := s.key()! + '/' + roster_component(subject)!
	if id.len > 506 { return error(unavailable) }
	return id
}

fn roster_id(id string) bool {
	if id.len > 506 || !id.starts_with(group_roster_prefix) { return false }
	parts := id.split('/')
	return parts.len == 5 && parts.all(thing_text(it))
}

fn known_group_id(id string) bool {
	return directory_id(id) || roster_id(id)
}

fn roster_source(name string) json2.Any {
	return json2.Any({
		'kind':   json2.Any('plugin')
		'plugin': 'pi.things'
		'name':   name
	})
}

// Starting a replacement connection suspends the old one's memberships.
// Only a subsequently verified snapshot can receive a new positive grant.
pub fn (t TestThings) connect_roster(source RosterScope, ctx context.Context) !TestRoster {
	source.key()!
	if !t.instance.plan.plugins.any(it.name == 'pi.things' && it.people != none) {
		return error(unavailable)
	}
	generation := rand.uuid_v4()
	roster := TestRoster{t, source, generation}
	roster.request('connectRoster', '{}', ctx)!
	return roster
}

fn (r TestRoster) request(method string, payload string, ctx context.Context) !string {
	return r.things.request(method, encode({
		'source':     thing_json(json2.encode(r.source))!
		'generation': json2.Any(r.generation)
		'data':       thing_json(payload)!
	}), ctx)!
}

pub fn (r TestRoster) sync_people(members []RosterPerson, exclude string, ctx context.Context) ![]Enrolled {
	if members.len > 256 { return error(unavailable) }
	args := encode({
		'members': thing_json(json2.encode(members))!
		'exclude': json2.Any(exclude)
	})
	raw := r.request('syncPluginPeople', args, ctx)!
	return json2.decode[[]Enrolled](raw, strict: true)!
}

pub fn (r TestRoster) sync_groups(groups []RosterGroup, ctx context.Context) ! {
	if groups.len > 256 { return error(unavailable) }
	r.request('syncPluginGroups', json2.encode(groups), ctx)!
}

pub fn (r TestRoster) verify(ctx context.Context) ! {
	r.request('verifyRoster', '{}', ctx)!
}

pub fn (r TestRoster) disconnect(ctx context.Context) ! {
	r.request('disconnectRoster', '{}', ctx)!
}

fn (mut v PeopleView) roster_operation(method string, args map[string]json2.Any) !json2.Any {
	source := json2.decode[RosterScope](encode(field(args, 'source')), strict: true)!
	key := source.key()!
	generation := str_field(args, 'generation')
	if args.len != 3 || !label(generation) { return error(unavailable) }
	body := encode(field(args, 'data'))
	if method == 'connectRoster' {
		if key !in v.sources && v.sources.len >= 128 { return error(unavailable) }
		v.suspend_roster(key)!
		v.sources[key] = RosterRegistration{ generation: generation }
		return json2.Any(json2.null)
	}
	old := v.sources[key] or { return error(unavailable) }
	if !contracts.plugin_roster_turn(key in v.sources, old.generation == generation, old.synced,
		method == 'verifyRoster') {
		return error(unavailable)
	}
	match method {
		'syncPluginPeople' {
			snapshot := thing_args(body)!
			rows := json2.decode[[]RosterPerson](encode(field(snapshot, 'members')), strict: true)!
			joined := v.enroll(source, rows, str_field(snapshot, 'exclude'))!
			return thing_json(json2.encode(joined))!
		}
		'syncPluginGroups' {
			rows := json2.decode[[]RosterGroup](body, strict: true)!
			v.reconcile_groups(source, rows)!
			v.sources[key] = RosterRegistration{ ...old, synced: true }
		}
		'verifyRoster' { v.sources[key] = RosterRegistration{ ...old, verified: true } }
		'disconnectRoster' {
			v.suspend_roster(key)!
			v.sources.delete(key)
		}
		else { return error(unavailable) }
	}
	return json2.Any(json2.null)
}
