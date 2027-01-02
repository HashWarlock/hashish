module testing

import hashish.internal.contracts
import json2
import rand
import time

// Position in this list is the method's wire index. A named tool must
// belong to the exact reviewed build, including its argument validator.
pub struct SessionMethod {
pub:
	tool string
	tick string
}

// A page hold owns one private worker. Loading a registration does not
// start it. The host's permit is independent of the caller's item role.
pub fn (h Host) compiled_session_object(plugin Plugin, version int, fingerprint string, ticks []string, methods []SessionMethod) !SessionObject {
	image := plugin.compiled_worker or { return error(unavailable) }
	if image.spec.name != plugin.name || image.build.input.kind != 'worker'
		|| methods.len !in 1 .. 33 {
		return error(unavailable)
	}
	mut registered := []FacetTool{}
	mut required := map[int]string{}
	for i, entry in methods {
		if entry.tick !in ticks || registered.any(it.name == entry.tool) {
			return error(unavailable)
		}
		matches := image.build.tools.filter(it.name == entry.tool)
		if matches.len != 1 { return error(unavailable) }
		registered << matches[0]
		required[i] = entry.tick
	}
	return SessionObject{
		owner:         h.instance
		name:          plugin.name
		version:       version
		fingerprint:   fingerprint
		ticks:         ticks.clone()
		requires_tick: required.clone()
		admit:         fn [h, image, registered, required] (caller SessionCaller, params json2.Any) !ObjectBinding {
			if params !is map[string]json2.Any || params.as_map().len != 1 || 'session' !in params.as_map() {
				return error(unavailable)
			}
			mut indices := []int{}
			for i, _ in registered {
				if required[i] in caller.ticks { indices << i }
			}
			if indices.len == 0 { return error(unavailable) }
			actor := Actor{ kind: 'person', id: caller.person }
			begin := time.now().unix()
			session := caller.session
			digest := image.spec.digest
			lease := image.build.deadline('session', digest, session, '', actor)
			if lease <= begin || !h.instance.live() || !h.instance.tree.intact() {
				return error(unavailable)
			}
			child := image.launch(Runtime{ kind: 'worker', session: session, dirs: h.runtime.dirs })!
			live := fn [h, image, digest, session, actor, begin, lease] () bool {
				if !h.instance.live() || !h.instance.tree.intact() { return false }
				current := image.build.deadline('session', digest, session, '', actor)
				return contracts.plugin_publish(begin, time.now().unix(), lease, current, false)
					&& image.build.deadline('publish', digest, '', '', Actor{}) > time.now().unix()
			}
			return ObjectBinding{
				methods: indices
				live:    live
				invoke:  fn [image, registered, required, child, caller, actor, digest, session, live] (method int, args json2.Any) !json2.Any {
					tool := registered[method] or { return error(unavailable) }
					tick := required[method] or { return error(unavailable) }
					if tick !in caller.ticks || !tool.accept(args) { return error(unavailable) }
					initiated := time.now().unix()
					allowed := image.build.deadline('session_method', digest, session, tool.name, actor)
					if allowed <= initiated || !live() { return error(unavailable) }
					// The host writes this envelope and makes one correlated call.
					// User arguments cannot replace its identity or receipt.
					result := facet_answer(child, tool.name, {
						'session':    json2.Any(session)
						'callerKey':  caller.caller_key
						'agentThing': caller.agent_thing
						'tick':       tick
						'receipt':    rand.uuid_v4()
						'arguments':  args
					})!
					after := image.build.deadline('session_method', digest, session, tool.name, actor)
					if !contracts.plugin_publish(initiated, time.now().unix(), allowed, after, false) {
						return error(unavailable)
					}
					return result
				}
				close:   fn [child] () ! { child.close() }
			}
		}
	}
}
