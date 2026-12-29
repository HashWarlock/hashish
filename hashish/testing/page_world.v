module testing

import context
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { str_field }
import json2
import strings

pub struct WorldOptions {
pub:
	server Options
	listener ListenerOptions
	role string = 'editor'
	name string = 'Anna'
	viewport Viewport
	allow_warnings_reason string
}

@[noinit]
pub struct PageWorld {
pub:
	page OpenedPage
	writes StoreWrites
	pi string
	team string
	party string
}

fn (w StoreWrites) identify(mode int, role string, name string) !string {
	// Check the owner for every mode so a malformed adapter answer
	// cannot make an invited or newly created person the owner.
	root := w.store.request('machineOwner', '{}', w.ctx) or { return error(page_unavailable) }
	owner := str_field(thing_args(root)!, 'person')
	if !world_id(owner) { return error(page_unavailable) }
	mut id := ''
	mut made := false
	mut assigned := false
	match mode {
		1 { id = owner }
		2 {
			invite := w.write('createInvite', {
				'workspace': json2.Any(w.team)
				'role': 'viewer'
				'by': thing_args(world_party('person', owner))!
			})!
			if invite !is map[string]json2.Any { return error(page_unavailable) }
			link := str_field(invite.as_map(), 'link')
			if !thing_text(link) { return error(page_unavailable) }
			reply := w.write('redeemInvite', { 'link': json2.Any(link), 'name': name })!
			if reply !is map[string]json2.Any { return error(page_unavailable) }
			id = str_field(reply.as_map(), 'person')
			made = str_field(reply.as_map(), 'kind') == 'made'
		}
		3 {
			id = w.create_person(name)!
			if id == owner { return error(page_unavailable) }
			w.role(world_party('person', id), role, '', '')!
			assigned = true
		}
		else { return error(page_unavailable) }
	}
	if !contracts.world_sign_in(mode, w.cases.active() && !thing_cancelled(w.ctx), world_id(id),
		owner == id, made, assigned) { return error(page_unavailable) }
	return id
}

// The private server owns the fixture directory, browser and sign-in.
// Failure at any step closes that server before returning.
pub fn page_world(cases CaseWaits, options WorldOptions, driver PageDriver, ctx context.Context) !PageWorld {
	mode := contracts.world_identity(options.role, world_text(options.name),
		cases.active() && !thing_cancelled(ctx))
	if mode == 0 { return error(page_unavailable) }
	mut selected_plugins := options.server.plugins.clone()
	selected_plugins << test_places('pi')!.plugin()
	mut omit := options.server.leave_out.clone()
	for plugin in options.server.built_in {
		if plugin.name in ['pi.chrome', 'pi.home', 'pi.onboarding'] && plugin.name !in omit {
			omit << plugin.name
		}
	}
	host := test_server(Options{ ...options.server, plugins: selected_plugins, leave_out: omit })!
	mut started := false
	defer { if !started { host.close() or {} } }
	site := host.loopback(options.listener)!
	store := host.things_store(ctx) or { return error(page_unavailable) }
	if !world_id(store.pi) { return error(page_unavailable) }
	root := StoreWrites{ctx, cases, store, store.pi}
	team := root.workspace('Team', store.pi, '')!
	if team == store.pi { return error(page_unavailable) }
	writes := StoreWrites{ctx, cases, store, team}
	id := writes.identify(mode, options.role, options.name)!
	linked := site.link_page(cases, PageOptions{
		person: id
		viewport: options.viewport
		allow_warnings_reason: options.allow_warnings_reason
	}, driver)!
	if !cases.active() || thing_cancelled(ctx) { return error(page_unavailable) }
	started = true
	return PageWorld{OpenedPage{ ...linked, owned: true }, writes, store.pi, team, world_party('person', id)}
}

pub fn (w PageWorld) close() ! {
	w.page.close()!
}

pub fn (w PageWorld) shows(selector string) ! {
	w.page.browser.wait_for(selector, fn (element BrowserElement) bool { return element.found })!
}

pub fn (w PageWorld) gone(selector string) !bool {
	return !w.page.browser.element(selector)!.found
}

// Match the UTF-8 form encoding of URLSearchParams, including spaces,
// literal plus signs and tilde. Keep all input out of the URL authority.
fn world_encoded(value string) string {
	mut out := strings.new_builder(value.len)
	for b in value.bytes() {
		if b.is_alnum() || b in [`*`, `-`, `.`, `_`] {
			out.write_u8(b)
		} else if b == 32 {
			out.write_u8(`+`)
		} else {
			out.write_u8(`%`)
			out.write_string(b.hex().to_upper())
		}
	}
	return out.str()
}

fn world_path(team string, probe string, params map[string]string) !string {
	place := if 'w' in params { params['w'] } else { team }
	if !contracts.world_probe(world_id(place), world_id(probe), 'probe' !in params,
		params.len, probe.len) { return error(page_unavailable) }
	mut path := '/w/' + place + '?probe=' + probe + '&w=' + place
	for key, value in params {
		if key == 'w' { continue }
		if !world_id(key) || value.len > 1024 || !utf8.validate_str(value) || value.contains_u8(0) {
			return error(page_unavailable)
		}
		path += '&' + key + '=' + world_encoded(value)
		if path.len > 4096 { return error(page_unavailable) }
	}
	return path
}

pub fn (w PageWorld) probe(name string, params map[string]string) ! {
	path := world_path(w.team, name, params)!
	t := w.page.browser.begin('probe', contracts.world_probe(true, true, true, params.len, path.len), 1)!
	defer { t.end(false, true) }
	t.send('probe', path, '')!
}
