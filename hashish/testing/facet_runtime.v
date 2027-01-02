module testing

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.nativefs
import hashish.internal.pluginworker
import json2
import rand
import time

struct CompiledImage {
	build BuildRequest
	spec  pluginworker.Spec
	bytes []u8
}

struct BuildOrigin {
	root   string
	id     nativefs.LocalIdentity
	path   string
	layout FacetLayout
}

struct CompiledServer {
	image  CompiledImage
	origin BuildOrigin
}

fn (c CompiledServer) approval_deadline() i64 {
	return c.image.build.deadline('publish', c.image.spec.digest, '', '', Actor{})
}

fn (c CompiledServer) permitted() bool {
	return c.approval_deadline() > time.now().unix()
}

fn (c CompiledServer) start(rt Runtime) !ServerFacet {
	handler, stop := c.image.mount(rt)!
	return ServerFacet{command: handler, close: stop}
}

fn (r BuildRequest) bind_image(data []u8, origin BuildOrigin) !Plugin {
	image := CompiledImage{
		build: r
		spec:  pluginworker.Spec{
			name:    r.input.name
			digest:  model.sha(data.bytestr())
			members: r.members.clone()
		}
		bytes: data
	}
	check := fn [image] () bool {
		return image.build.deadline('publish', image.spec.digest, '', '', Actor{}) > time.now().unix()
	}
	if r.input.kind == 'web' {
		return web_plugin(r, data, image.spec.digest, check)!
	}
	if r.input.kind == 'server' {
		return Plugin{
			name:         r.input.name
			approved:     check
			declarations: [Declaration{
				kind:  .server_commands
				items: r.members.map(Item{ key: it, reference: it })
			}]
			compiled_server: CompiledServer{image, origin}
		}
	}
	mut tools := []Tool{}
	for tool in r.tools {
		tools << Tool{
			name:        tool.name
			version:     tool.version
			replay_safe: tool.replay_safe
			sequential:  tool.sequential
			accept:      tool.accept
			// Only a successfully mounted worker supplies an implementation.
			execute:     fn (_ string, _ json2.Any) !json2.Any { return error(unavailable) }
		}
	}
	return Plugin{
		name:     r.input.name
		approved: check
		tools:    tools
		compiled_worker: image
		worker:   fn [image] (rt Runtime) !WorkerFacet { return image.load(rt)! }
	}
}

// Each host gets its own private child, even on cache hits and reloads.
// Only the approved snapshot is staged. No PATH lookup, global extension
// configuration or checkout file is consulted to start a child.
fn (image CompiledImage) launch(rt Runtime) !pluginworker.Worker {
	r := image.build
	if rt.kind != r.input.kind || r.deadline('publish', image.spec.digest, '', '', Actor{}) <= time.now().unix() {
		return error(unavailable)
	}
	session := rt.session
	principal := model.sha('fixture/' + rt.kind + '/' + session)
	room := rand.uuid_v4()
	spec := image.spec
	key := pluginworker.binding(principal, 'fixture', room, spec)!
	base := pluginworker.captured(rt.dirs.root, spec, image.bytes)!
	child := base.start(rt.dirs.root, principal, 'fixture', room,
		fn [r, principal, room, key, spec, session] (who string, product string, id string, name string,
			binding string, member string) i64 {
			if who != principal || product != 'fixture' || id != room || name != spec.name
				|| binding != key || (member != '' && member !in spec.members) {
				return 0
			}
			mode := if member == '' { 'start' } else { 'member' }
			return r.deadline(mode, spec.digest, session, member, Actor{})
		}) or {
		base.close() or {}
		return error(unavailable)
	}
	// Prevent a second launch. The live child holds the last reference,
	// so the image disappears when the underlying process is reaped.
	base.close() or {
		child.close()
		return error(unavailable)
	}
	return child
}

fn facet_answer(child pluginworker.Worker, member string, data map[string]json2.Any) !json2.Any {
	body := child.call(member, model.encode(json2.Any(data))) or { return error(unavailable) }
	value := model.parse_json(body) or { return error(unavailable) }
	if !model.unique_json_keys(body, value) { return error(unavailable) }
	return value
}

fn (image CompiledImage) mount(rt Runtime) !(Handler, Cleanup) {
	child := image.launch(rt)!
	handler := fn [image, child] (actor Actor, member string, args json2.Any) !json2.Any {
		r := image.build
		if member !in r.members { return error(unavailable) }
		begin := time.now().unix()
		lease := r.deadline('command', image.spec.digest, '', member, actor)
		if lease <= begin { return error(unavailable) }
		value := facet_answer(child, member, {
			'kind':      json2.Any(actor.kind)
			'actor':     actor.id
			'arguments': args
		})!
		current := r.deadline('command', image.spec.digest, '', member, actor)
		if !contracts.plugin_publish(begin, time.now().unix(), lease, current, false) {
			return error(unavailable)
		}
		return value
	}
	release := fn [child] () ! { child.close() }
	return handler, release
}

fn (image CompiledImage) load(rt Runtime) !WorkerFacet {
	child := image.launch(rt)!
	mut ready := false
	defer { if !ready { child.close() } }
	session := rt.session
	mut sections := map[string]string{}
	if image.build.prompt {
		fields := facet_answer(child, 'sections', {
			'session': json2.Any(session)
		})!
		if fields !is map[string]json2.Any || fields.as_map().len > 64 { return error(unavailable) }
		for key, value in fields.as_map() {
			if !label(key) || value !is string { return error(unavailable) }
			sections[key] = value.str()
		}
	}
	mut actions := map[string]WorkerAction{}
	for tool in image.build.tools {
		member := tool.name
		actions[member] = fn [child, session, member] (receipt string, args json2.Any) !json2.Any {
			return facet_answer(child, member, {
				'session':   json2.Any(session)
				'receipt':   receipt
				'arguments': args
			})!
		}
	}
	ready = true
	return WorkerFacet{
		sections: sections
		actions:  actions
		close:    fn [child] () ! { child.close() }
	}
}
