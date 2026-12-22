module engine

import hashish.internal.canvas
import hashish.internal.contracts
import hashish.internal.discussion
import hashish.internal.memory { memory_graph }
import hashish.internal.model { Graph, field, sorted_keys, str_field, valid_digest }
import hashish.internal.productmap
import hashish.internal.storage { read_object }
import json2
import os

// Resolve only native, single-step skills. A composite skill does not grant
// the browser permission to invoke its component tools independently.
fn (h Harness) map_skills(actor string, workflow_only bool) map[string]string {
	mut allowed := map[string]string{}
	view := h.broker.permits(actor, 'map.view')
	case_read := h.broker.permits(actor, 'case.get')
	for name in sorted_keys(h.broker.skills.keys()) {
		skill := h.broker.skills[name]
		if skill.steps.len != 1 || skill.worker.name != '' { continue }
		tool := skill.steps[0]
		if tool !in ['map.view', 'case.get'] && contracts.map_operation(tool, 3, true, true) == 0 {
			continue
		}
		granted := if _ := h.broker.authorize(actor, name) { true } else { false }
		lifecycle := tool.starts_with('case.') || tool == 'memory.record'
		if contracts.map_admission(workflow_only, view, granted, lifecycle, case_read) && tool !in allowed {
			allowed[tool] = name
		}
	}
	return allowed
}

fn (h Harness) map_snapshot(host Host, skills map[string]string) !json2.Any {
	product := h.broker.product_id
	comments := discussion.list(h.root, product, h.graph)!
	history := if 'case.get' in skills { memory_graph(h.root, product)! } else { Graph{} }
	return productmap.snapshot(h.product, h.graph, history, comments, host.user, sorted_keys(skills.keys()))
}

// The same skills can be granted explicitly for authenticated CLI and MCP
// calls. A write alone never conveys visibility into a private discussion.
fn (h Harness) map_tool(host Host, tool string, args map[string]json2.Any) !json2.Any {
	skills := h.map_skills(host.actor, false)
	if tool !in skills || host.user == '' { return error('Map access denied') }
	if tool == 'map.view' {
		return productmap.portfolio([h.map_snapshot(host, skills)!], args)!
	}
	return discussion.append(h.root, h.broker.product_id, host.actor + '@' + host.user, tool, args, h.graph)!
}

fn (h Harness) map_request(host Host, op Operation, access UserAccess) !json2.Any {
	skills := h.map_skills(host.actor, access.workflow_only)
	if 'map.view' !in skills { return error('Direct map access required') }
	if op.action == 'map.connect' {
		return {
			'user':    json2.Any(host.user)
			'product': h.broker.product_id
		}
	}
	if op.action == 'map.read' {
		span := host.trace.start(host.actor, 'tool.map.view', '')!
		result := h.map_snapshot(host, skills) or {
			span.finish('failure')!
			return err
		}
		span.finish('success')!
		return result
	}
	tool := str_field(op.request, 'tool')
	if str_field(op.request, 'product') != h.broker.product_id {
		return error('Product changed')
	}
	name := skills[tool] or { return error('Map operation denied') }
	return h.invoke(host, name, field(op.request, 'args').as_map())!
}

struct MapSource {
	root    string
	host    Host
	product string
}

struct MapSession {
	sources []MapSource
}

fn map_source(root string, host Host) !MapSource {
	result := host.call(root, Operation{ action: 'map.connect' })!.as_map()
	return MapSource{root, Host{ ...host, user: str_field(result, 'user') }, str_field(result, 'product')}
}

// All sources are chosen locally by the launcher, before binding a socket.
// Each product has its own reviewed policy and a common signed-in subject.
fn map_session(root string, host Host, path string) !MapSession {
	first := map_source(root, host)!
	mut sources := [first]
	if path == '' { return MapSession{sources} }
	if !os.is_abs_path(path) { return error('Use an absolute portfolio path') }
	config := read_object(path)!
	items := field(config, 'products')
	if config.len != 1 || items !is []json2.Any || items.as_array().len > 15 {
		return error('Expected up to 15 additional products')
	}
	for item in items.as_array() {
		if item !is map[string]json2.Any { return error('Expected a portfolio entry') }
		entry := item.as_map()
		dir := str_field(entry, 'root')
		policy := str_field(entry, 'policy')
		approval := str_field(entry, 'approvalDigest')
		if entry.keys().any(it !in ['root', 'policy', 'agent', 'approvalDigest'])
			|| !os.is_abs_path(dir) || ('policy' in entry && !os.is_abs_path(policy))
			|| !valid_digest(approval) || str_field(entry, 'agent') == '' {
			return error('Invalid portfolio entry. Use absolute paths, agent and approvalDigest.')
		}
		source := map_source(dir, Host{
			path:     policy
			actor:    str_field(entry, 'agent')
			approval: approval
			user:     first.host.user
			identify: first.host.identify
		})!
		if sources.any(it.product == source.product) { return error('Duplicate portfolio product') }
		sources << source
	}
	return MapSession{sources}
}

fn (session MapSession) handle(request map[string]json2.Any) !json2.Any {
	tool := str_field(request, 'tool')
	product := str_field(request, 'product')
	args := field(request, 'args')
	route := contracts.map_operation(tool, request.len, args is map[string]json2.Any, product != '')
	if route == 1 {
		mut snapshots := []json2.Any{}
		for source in session.sources {
			part := source.host.call(source.root, Operation{ action: 'map.read' }) or {
				return error('Cannot refresh the map. Check sign-in, product sync and policy approval.')
			}
			if str_field(field(part.as_map(), 'product').as_map(), 'id') != source.product {
				return error('Product changed. Restart My Map.')
			}
			snapshots << part
		}
		return productmap.portfolio(snapshots, args.as_map()) or {
			return error('Invalid map filters or decision records')
		}
	}
	if route in [2, 3] {
		for source in session.sources {
			if source.product != product { continue }
			action := if route == 2 { 'map.context' } else { 'map.write' }
			return source.host.call(source.root, Operation{ action: action, request: request }) or {
				// Never echo user-controlled arguments or internal paths to the browser.
				return error('Request declined. Check permissions, fields and the latest revision.')
			}
		}
	}
	return error('Unknown map request')
}

pub fn serve_map(root string, path string) ! {
	session := map_session(root, harness_host(path), os.getenv('HASHISH_MAP_PORTFOLIO'))!
	canvas.serve(session)!
}
