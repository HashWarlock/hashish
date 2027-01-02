module testing

import hashish.internal.contracts
import hashish.internal.model { str_field }
import json2

// Trusted host code supplies a fresh answer without starting a worker.
// Advance generation when authority is withdrawn, even if later restored.
pub struct SessionAccess {
pub:
	generation  i64
	agent_thing string
	ticks       []string
	refused     bool
}

pub struct SessionRoute {
	directory ?&PeopleDirectory
pub:
	session string
	access  fn (Actor) SessionAccess @[required]
	objects []SessionObject
}

// This is the only identity passed on to the worker. A sign-in, bearer,
// and the caller's permissions on other objects stay at the host.
pub struct SessionCaller {
pub:
	session     string
	person      string
	caller_key  string
	agent_thing string
	ticks       []string
}

pub struct SessionObject {
	owner ?&Instance
pub:
	name          string
	version       int
	fingerprint   string
	ticks         []string
	requires_tick map[int]string
	admit         fn (SessionCaller, json2.Any) !ObjectBinding @[required]
}

fn session_name(name string) bool {
	return label(name) && name !in ['.', '..']
}

fn hold_target(address []json2.Any) !string {
	if address.len != 2 || address[0] !is string || address[1] !is map[string]json2.Any {
		return error(unavailable)
	}
	args := address[1].as_map()
	if address[0].str() == 'server' && args.len == 0 { return '' }
	name := str_field(args, 'session')
	if address[0].str() != 'session' || args.len != 1 || !session_name(name) {
		return error(unavailable)
	}
	return name
}

fn session_parameters(session string, params json2.Any) bool {
	if params !is map[string]json2.Any { return false }
	for k, _ in params {
		if k in ['actor', 'principal', 'signIn', 'callerKey', 'caller', 'bearer', 'ticks', 'granted'] {
			return false
		}
	}
	return 'session' !in params || str_field(params, 'session') == session
}

fn session_granted(kind int, own bool, declared []string, answer SessionAccess) []string {
	mut granted := []string{}
	for tick in declared {
		if contracts.session_object_tick(kind, own, true, answer.agent_thing != '', tick in answer.ticks) {
			granted << tick
		}
	}
	return granted
}

fn (obj SessionObject) routed(instance &Instance, route SessionRoute) !TestObject {
	if owner := obj.owner {
		if owner != instance { return error(unavailable) }
	}
	session := route.session
	access := route.access
	directory := route.directory
	if obj.ticks.len > 256 || obj.requires_tick.len > 256 { return error(unavailable) }
	for i, name in obj.ticks {
		if !label(name) || name in obj.ticks[..i] { return error(unavailable) }
	}
	for index, tick in obj.requires_tick {
		if index < 0 || index > 255 || tick !in obj.ticks { return error(unavailable) }
	}
	declared := obj.ticks.clone()
	required := obj.requires_tick.clone()
	open := obj.admit
	return TestObject{
		name:        obj.name
		version:     obj.version
		fingerprint: obj.fingerprint
		admit:       fn [instance, session, access, declared, required, open, directory] (actor Actor, params json2.Any) !ObjectBinding {
			signed := instance.signed_person(actor)
			matched := session_parameters(session, params)
			if !signed || !matched { return error(unavailable) }
			observed := access(actor)
			answer := SessionAccess{ ...observed, ticks: observed.ticks.clone() }
			given := session_name(answer.agent_thing) && 'read' in answer.ticks
			decision := contracts.session_link(1, given, answer.refused)
			if !contracts.session_page_route(signed, session_name(session), matched, decision, answer.generation) {
				if decision == 2 { return error('worker_refused') }
				return error(unavailable)
			}
			granted := session_granted(1, false, declared, answer)
			mut permissions := []int{}
			for i, tick in declared {
				if tick in granted { permissions << i }
			}
			caller := SessionCaller{session, actor.id, 'person:' + actor.id, answer.agent_thing, granted.clone()}
			unwatch := if d := directory {
				d.retain_session(actor, session, answer)!
			} else {
				Cleanup(fn () ! {})
			}
			bound := open(caller, params) or {
				unwatch()!
				return error(unavailable)
			}
			stop := bound.close
			mut methods := []int{}
			mut payloads := map[int]PayloadMethod{}
			for method in bound.methods {
				tick := required[method] or { '' }
				if contracts.session_method(method, method in required, tick in declared, tick in granted) {
					methods << method
					if entry := bound.payloads[method] { payloads[method] = entry }
				}
			}
			valid := checked_slots(bound.methods) && valid_payloads(bound)
			active := bound.live
			return ObjectBinding{
				...bound
				permissions: permissions
				methods:     methods
				payloads:    payloads
				close:       fn [unwatch, stop] () ! {
					unwatch()!
					stop()!
				}
				live:        fn [valid, active, instance, actor, access, answer] () bool {
					if !valid || !instance.signed_person(actor) || !active() { return false }
					current := access(actor)
					return contracts.session_route_current(!current.refused, current.agent_thing == answer.agent_thing,
						answer.generation, current.generation, current.ticks == answer.ticks)
				}
			}
		}
	}
}

fn (h Host) session_routes(routes []SessionRoute) !map[string][]TestObject {
	if routes.len > 64 { return error(unavailable) }
	mut hosts := map[string][]TestObject{}
	for route in routes {
		if !session_name(route.session) || route.session in hosts || route.objects.len !in 1 .. 65 {
			return error(unavailable)
		}
		if d := route.directory {
			if d.host != h.instance { return error(unavailable) }
		}
		mut registered := []TestObject{}
		for obj in route.objects {
			registered << obj.routed(h.instance, route)!
		}
		hosts[route.session] = test_objects(registered)!
	}
	return hosts
}
