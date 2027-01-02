module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, parse_json, unique_json_keys }
import json2

// This adapter runs entirely in the test executable. Server methods are
// privileged. Only the separate sharing callback receives client actions.
pub struct ThingRequest {
pub:
	method string
	args   string = '{}'
	limit  int
	after  string
}

pub type ThingFactory = fn (Runtime) !ThingService

pub struct ThingService {
	directory ?&PeopleDirectory
pub:
	invoke fn (ThingRequest, context.Context) !string @[required]
	share  ?fn (Actor, ThingRequest, context.Context) !string
	close  Cleanup @[required]
}

struct BoundThings {
	pi      string
	service ThingService
}

@[noinit]
pub struct TestThings {
	instance &Instance
	service  ThingService
pub:
	pi string
}

fn thing_cancelled(ctx context.Context) bool {
	mut current := ctx
	return current.err() !is none
}

fn thing_json(raw string) !json2.Any {
	if raw.len !in 1 .. 1048577 { return error(unavailable) }
	value := parse_json(raw) or { return error(unavailable) }
	if !unique_json_keys(raw, value) { return error(unavailable) }
	return value
}

fn thing_args(raw string) !map[string]json2.Any {
	value := thing_json(raw)!
	if value !is map[string]json2.Any { return error(unavailable) }
	return value.as_map()
}

fn thing_text(value string) bool {
	return value.len in 1 .. 513 && value.trim_space() != ''
		&& !value.bytes().any(it < 32 || it == 127)
}

// Bind once for each running server. Initialization is serialized apart
// from the host lock. A failed first read must release the reference and
// leave the next caller free to acquire a new one.
pub fn (h Host) things_store(ctx context.Context) !TestThings {
	mut s := h.instance
	s.enter()!
	defer { s.work.done() }
	s.binding.lock()
	defer { s.binding.unlock() }
	if !s.live() || s.plan.tier == 2 || thing_cancelled(ctx) { return error(unavailable) }
	if ready := s.things { return TestThings{s, ready.service, ready.pi} }
	for plugin in s.plan.plugins {
		if plugin.name != 'pi.things' { continue }
		service := if config := plugin.people {
			people_service(s, config)!
		} else {
			open := plugin.things or { return error(unavailable) }
			open(h.runtime)!
		}
		mut accepted := false
		defer {
			if !accepted {
				service.close() or { s.failed = true }
			}
		}
		if !s.live() || thing_cancelled(ctx) { return error(unavailable) }
		result := thing_json(service.invoke(ThingRequest{ method: 'pi' }, ctx)!)!
		if !contracts.fixture_things_bound(s.live(), s.plan.tier != 2, plugin.name == 'pi.things',
			thing_cancelled(ctx), result is string && thing_text(result.str())) {
			return error(unavailable)
		}
		pi := result.str()
		s.things = BoundThings{pi, service}
		s.policies.signal()
		accepted = true
		return TestThings{s, service, pi}
	}
	return error(unavailable)
}

const thing_methods = ['make', 'makeWorkspace', 'remove', 'removeWorkspace', 'setArchived', 'move',
	'moveWorkspace', 'moveReport', 'rename', 'renameWorkspace', 'setRole', 'unsetRole', 'elevate',
	'takeBack', 'setSwitch', 'setDefaults', 'setPrivate', 'setOpensWith', 'setDefaultApp',
	'createPerson', 'renamePerson', 'setOwner', 'makeGroup', 'makeWorkspaceGroup', 'renameGroup',
	'addToGroup', 'removeFromGroup', 'deleteEverythingFrom', 'createInvite', 'redeemInvite', 'setFacts',
	'setMark']

// Server-side fixture setup only. Never use this call to dispatch browser,
// model or worker input. The linked store defines each method's schema.
pub fn (t TestThings) call(method string, args string, ctx context.Context) !string {
	if method !in thing_methods && !(method in ['revokeInvite', 'spendInvite', 'inviteLink']
		&& t.instance.plan.plugins.any(it.name == 'pi.things' && it.people != none)) {
		return error(unavailable)
	}
	input := thing_args(args)!
	if method == 'makeWorkspace' && t.registered_workspace(input) {
		return t.make_pending_workspace(input, ctx)!
	}
	if method == 'make' {
		if d := t.service.directory {
			if d.registered_kind(input) { return t.registered_args(input, ctx)! }
		}
	}
	return t.request(method, encode(input), ctx)!
}

fn (t TestThings) request(method string, args string, ctx context.Context) !string {
	mut s := t.instance
	s.enter()!
	defer { s.work.done() }
	if thing_cancelled(ctx) { return error(unavailable) }
	raw := t.service.invoke(ThingRequest{ method: method, args: args }, ctx)!
	answer := thing_json(raw)!
	if !s.live() || thing_cancelled(ctx) { return error(unavailable) }
	return encode(answer)
}

// The native test binding returns an explicit snapshot of the held list.
pub fn (t TestThings) made_pending(ctx context.Context) ![]string {
	raw := t.request('madePending', '{}', ctx)!
	items := thing_json(raw)!
	if items !is []json2.Any || items.as_array().len > 12800 { return error(unavailable) }
	return items.as_array().map(encode(it))
}
