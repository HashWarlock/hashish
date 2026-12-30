module engine

import hashish.internal.auth { Identity }
import hashish.internal.canvas
import hashish.internal.contracts
import hashish.internal.discussion
import hashish.internal.durable
import hashish.internal.layout
import hashish.internal.memory { memory_graph }
import hashish.internal.model { Graph, LayoutConflict, field, sorted_keys, str_field, string_list, strings_any, valid_digest }
import hashish.internal.productmap
import hashish.internal.roomlocale
import hashish.internal.roomplugins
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
		if tool !in ['map.view', 'map.layout', 'case.get'] && contracts.map_operation(tool, 3, true, true) == 0 {
			continue
		}
		granted := if _ := h.broker.authorize(actor, name) { true } else { false }
		lifecycle := tool.starts_with('case.') || tool == 'memory.record'
		if contracts.map_admission(workflow_only, view, granted, lifecycle, case_read) && tool !in allowed {
			allowed[tool] = name
		}
	}
	// Permissions may be registered independently. Resolve prerequisites
	// after scanning the registry so alphabetical skill order is irrelevant.
	for tool in ['vroom.read', 'vroom.stats', 'vroom.write', 'vroom.context', 'vroom.handoff', 'vroom.run', 'vroom.generate'] {
		if !contracts.vroom_granted(tool, 'map.view' in allowed, 'vroom.read' in allowed,
			'vroom.write' in allowed, 'vroom.context' in allowed, 'context.build' in allowed) {
			allowed.delete(tool)
		}
	}
	if 'vroom.generate' in allowed && ('vroom.run' !in allowed || h.model_providers(actor).len == 0) {
		allowed.delete('vroom.generate')
	}
	return allowed
}

// Only describe the agent admitted for this product. Keep each tool under
// its authorized skill in execution order. This does not grant the browser
// new actions: map_skills still governs every operation.
fn (h Harness) map_capabilities(actor string) json2.Any {
	mut skills := []json2.Any{}
	for name in sorted_keys(h.broker.skills.keys()) {
		skill := h.broker.authorize(actor, name) or { continue }
		skills << json2.Any({
			'name':  json2.Any(name)
			'tools': json2.Any(strings_any(skill.steps))
		})
	}
	agent := json2.Any({
		'name':   json2.Any(actor)
		'skills': json2.Any(skills)
	})
	return {
		'agents': json2.Any([agent])
	}
}

fn (h Harness) map_snapshot(host Host, skills map[string]string, interactive bool) !json2.Any {
	product := h.broker.product_id
	comments := discussion.list(h.root, product, h.graph)!
	history := if 'case.get' in skills { memory_graph(h.root, product)! } else { Graph{} }
	mut snapshot := productmap.snapshot(h.product, h.graph, history, comments, host.user,
		sorted_keys(skills.keys())).as_map().clone()
	mut entry := field(snapshot, 'product').as_map().clone()
	entry['capabilities'] = h.map_capabilities(host.actor)
	if interactive && !host.settings.snapshot().grouped_panes('map.view' in skills) {
		entry['tabsDisabled'] = true
	}
	if 'vroom.generate' in skills {
		entry['providers'] = h.model_providers(host.actor)
	}
	if 'vroom.read' in skills {
		rooms := durable.list(h.root, product)!
		if interactive {
			entry['vrooms'] = h.viewer_rooms(host, rooms)
			settings := h.plugin_settings(host, skills)
			entry['plugins'] = settings
			parts := roomplugins.context_page(product, rooms, settings, host.user != ''
				&& 'map.view' in skills, 'vroom.context' in skills) or { []json2.Any{} }
			if parts.len > 0 { entry['pageComponents'] = parts }
		} else {
			entry['vrooms'] = rooms
		}
	}
	snapshot['product'] = entry
	return snapshot
}

fn board_state(value json2.Any, editable bool) json2.Any {
	mut board := value.as_map().clone()
	if !editable { board.delete('removed') }
	board['editable'] = editable
	return board
}

// Authorize every product before reading a shared board. Search filters only
// affect the case projection, never the saved scope or the decision digest.
fn map_portfolio(root string, snapshots []json2.Any, filters map[string]json2.Any) !json2.Any {
	mut view := productmap.portfolio(snapshots, filters)!.as_map().clone()
	products := field(view, 'products').as_array()
	ids := products.map(str_field(it.as_map(), 'id'))
	editable := products.all('map.layout' in string_list(it.as_map(), 'permissions'))
	view['layout'] = board_state(layout.read(root, ids)!, editable)
	return view
}

// The same skills can be granted explicitly for authenticated CLI and MCP
// calls. A write alone never conveys visibility into a private discussion.
fn (h Harness) map_tool(host Host, tool string, args map[string]json2.Any) !json2.Any {
	skills := h.map_skills(host.actor, false)
	if tool !in skills || host.user == '' { return error('Map access denied') }
	if tool == 'map.view' {
		return map_portfolio(h.root, [h.map_snapshot(host, skills, false)!], args)!
	}
	actor := host.actor + '@' + host.user
	if tool == 'map.layout' {
		// CLI and MCP have no launcher portfolio. They can only edit the
		// single-product board, even if other boards share the same root.
		ids := if host.map_products.len == 0 { [h.broker.product_id] } else { host.map_products }
		return board_state(layout.apply(h.root, ids, actor, args)!, true)
	}
	return discussion.append(h.root, h.broker.product_id, actor, tool, args, h.graph)!
}

fn (h Harness) map_request(host Host, op Operation, access UserAccess) !json2.Any {
	skills := h.map_skills(host.actor, access.workflow_only)
	if 'map.view' !in skills { return error('Direct map access required') }
	if op.action in ['map.connect', 'map.pair.issue', 'map.pair.redeem', 'map.pair.check', 'map.pair.revoke'] {
		return {
			'user':    json2.Any(host.user)
			'product': h.broker.product_id
		}
	}
	if op.action == 'map.read' {
		span := host.trace.start(host.actor, 'tool.map.view', '')!
		result := h.map_snapshot(host, skills, true) or {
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
	if op.action == 'map.vroom.upload' {
		return h.upload_file(Host{...host, interactive_map: true}, op, skills)!
	}
	if op.action == 'map.vroom.seen' {
		return h.mark_seen(host, op, skills)!
	}
	if op.action.starts_with('map.dashboard.') {
		return h.dashboard_action(host, op, skills)!
	}
	if op.action.starts_with('map.preferences.') {
		return h.personal_action(host, op, skills)!
	}
	if op.action.starts_with('map.plugins.') {
		return h.plugin_preferences(host, op, skills)!
	}
	name := skills[tool] or { return error('Map operation denied') }
	if op.action == 'map.layout.check' {
		if tool != 'map.layout' { return error('Expected layout permission check') }
		return json2.Any(true)
	}
	args := field(op.request, 'args').as_map()
	h.check_interactive_feature(host, tool, args, skills)!
	result := h.invoke(Host{...host, interactive_map: true}, name, args)!
	if tool == 'vroom.stats' { return map_metric_numbers(result) }
	if tool == 'vroom.read' {
		if args.len == 1 && 'id' in args { return h.viewer_rooms(host, [result])[0] }
		if args.len == 0 {
			return { 'vrooms': json2.Any(h.viewer_rooms(host, field(result.as_map(), 'vrooms').as_array())) }
		}
	}
	return result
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

// Each secondary authorizes the edit with its current policy and identity.
// Only the primary runs the write skill and owns the SQLite transaction.
fn (session MapSession) edit_layout(args json2.Any) !json2.Any {
	for source in session.sources[1..] {
		source.host.call(source.root, Operation{
			action:  'map.layout.check'
			request: {
				'tool':    json2.Any('map.layout')
				'product': source.product
			}
		})!
	}
	first := session.sources[0]
	host := Host{ ...first.host, map_products: session.sources.map(it.product) }
	return host.call(first.root, Operation{
		action:  'map.write'
		request: {
			'tool':    json2.Any('map.layout')
			'product': first.product
			'args':    args
		}
	})!
}

// A single map.view reads products sequentially. Authenticate inside the
// first Host.call so a failed sign-in still emits its normal denial trace.
// Keep only the verified identity, never credentials or product grants.
fn map_view_identity(verify fn () !Identity) fn () !Identity {
	mut verified := Identity{}
	return fn [verify, mut verified] () !Identity {
		if verified.subject == '' { verified = verify()! }
		return verified
	}
}

fn (session MapSession) handle(request map[string]json2.Any) !json2.Any {
	if session.sources.len == 0 { return error('Empty map portfolio') }
	tool := str_field(request, 'tool')
	product := str_field(request, 'product')
	args := field(request, 'args')
	if contracts.prompt_upload_route(tool, request.len, args is map[string]json2.Any, product != '') {
		for source in session.sources {
			if product != source.product { continue }
			if source.host.user != session.sources[0].host.user { return error('Map user changed') }
			return source.host.call(source.root, Operation{
				action:  'map.vroom.upload'
				request: request
			}) or { return error('Cannot save this file. Check access, room revision and file name.') }
		}
		return error('Unknown map request')
	}
	if contracts.read_mark_route(tool, request.len, args is map[string]json2.Any, product != '') {
		for source in session.sources {
			if product != source.product { continue }
			if source.host.user != session.sources[0].host.user { return error('Map user changed') }
			return source.host.call(source.root, Operation{
				action:  'map.vroom.seen'
				request: request
			}) or { return error('Cannot save read position. Check access and refresh the room.') }
		}
		return error('Unknown map request')
	}
	if contracts.personal_route(tool, request.len, args is map[string]json2.Any) {
		return session.handle_personal(tool, args)!
	}
	if contracts.plugin_preference_route(tool, request.len, args is map[string]json2.Any, product != '') {
		return session.handle_plugin_settings(tool, product, request)!
	}
	if contracts.dashboard_route(tool, request.len, args is map[string]json2.Any) {
		return session.handle_dashboard(tool, args)!
	}
	route := contracts.map_operation(tool, request.len, args is map[string]json2.Any, product != '')
	if route == 1 {
		mut filters := args.as_map().clone()
		device := roomlocale.device(filters)!
		filters.delete('uiLanguages')
		first := session.sources[0].host
		if first.user == '' || session.sources.any(it.host.user != first.user) {
			return error('Map user changed')
		}
		// Only share a verifier within this request, for the same launcher
		// identity source. Always use a fresh check for the final product.
		share := session.sources.len > 2 && session.sources.all(it.host.identify == first.identify)
		identify := if share { map_view_identity(first.identify) } else { first.identify }
		mut snapshots := []json2.Any{}
		for i, source in session.sources {
			host := if share && i < session.sources.len - 1 {
				Host{ ...source.host, identify: identify }
			} else { source.host }
			part := host.call(source.root, Operation{ action: 'map.read' }) or {
				return error('Cannot refresh the map. Check sign-in, product sync and policy approval.')
			}
			if str_field(field(part.as_map(), 'product').as_map(), 'id') != source.product {
				return error('Product changed. Restart My Map.')
			}
			snapshots << part
		}
		view := map_portfolio(session.sources[0].root, snapshots, filters) or {
			return error('Cannot load map filters, decisions or layout')
		}
		return session.personal_view(view, snapshots[0], device)
	}
	if route == 4 {
		return session.edit_layout(args) or {
			if err is LayoutConflict { return err }
			return error('Layout edit declined. Check all product permissions and refresh the map.')
		}
	}
	if route in [2, 3] {
		for source in session.sources {
			if source.product != product { continue }
			action := if route == 2 { 'map.context' } else { 'map.write' }
			host := if tool == 'vroom.handoff' { session.portfolio_host(source.host) } else { source.host }
			return host.call(source.root, Operation{ action: action, request: request }) or {
				// Never echo user-controlled arguments or internal paths to the browser.
				// Host.call adds a trace ID. Only release the fixed guidance.
				if tool in ['vroom.generate', 'vroom.run'] && err.msg().all_before(' (trace ') == review_required {
					return error(review_required)
				}
				if tool.starts_with('vroom.') {
					return error('Vroom request declined. Refresh the room and check the revision, access and input.')
				}
				return error('Request declined. Check permissions, fields and the latest revision.')
			}
		}
	}
	return error('Unknown map request')
}

pub fn serve_map(root string, path string) ! {
	session := map_session(root, harness_host(path), os.getenv('HASHISH_MAP_PORTFOLIO'))!
	plugins := configured_plugins()!
	launch_map(session.configured(plugins.settings), none, worker_inbox())!
}

fn worker_inbox() ?chan ViewMessage {
	if os.getenv('HASHISH_VROOM_WORKERS') != '1' { return none }
	return chan ViewMessage{}
}

fn launch_map(session MapSession, control ?canvas.Lifecycle, workers ?chan ViewMessage) ! {
	if inbox := workers {
		return serve_worker_map(session, control, inbox, [])
	}
	serve_map_endpoints(session, session, control)!
}

// The canvas parses JSON into IEEE-754 numbers. Preserve exact integer
// counters outside the safe range while leaving CLI and MCP types intact.
fn map_metric_numbers(value json2.Any) json2.Any {
	match value {
		i64 {
			if value > 9007199254740991 { return value.str() }
		}
		[]json2.Any {
			return value.map(map_metric_numbers(it))
		}
		map[string]json2.Any {
			mut result := map[string]json2.Any{}
			for label, item in value { result[label] = map_metric_numbers(item) }
			return result
		}
		else {}
	}
	return value
}
