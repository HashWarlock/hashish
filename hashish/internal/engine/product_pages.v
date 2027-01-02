module engine

import hashish.internal.canvas
import hashish.internal.contracts
import hashish.internal.model { field, str_field, string_list }
import hashish.internal.roomplugins
import json2
import os

// The caller has already opened each deployment for its own product.
// One component root is shared by the signed-in map's tabs.
// No request can choose a mount, an identity, a release or a callback.
struct ProductPages {
	handler canvas.Handler
	session MapSession
	pages   map[string]roomplugins.ProductPage
}

fn bind_map_pages(session MapSession, handler canvas.Handler, pages []roomplugins.ProductPage) !ProductPages {
	if session.sources.len == 0 || pages.len > session.sources.len {
		return error('Invalid product pages')
	}
	mut attached := map[string]roomplugins.ProductPage{}
	for page in pages {
		mut found := false
		for source in session.sources {
			if !page.matches(source.root, source.product, source.host.user) { continue }
			if source.host.user != session.sources[0].host.user || source.product in attached {
				return error('Invalid product pages')
			}
			attached[source.product] = page
			found = true
			break
		}
		if !found { return error('Invalid product pages') }
	}
	return ProductPages{handler, session, attached}
}

fn (app ProductPages) close() {
	for _, page in app.pages { page.close() }
}

// A fresh broker read also checks that the login still matches the
// session. A malformed filter from a paired tab must not destroy mounts.
fn (app ProductPages) recheck_viewers(rendered []int) ! {
	mut denied := false
	for i, source in app.session.sources {
		if rendered.len > 0 && i !in rendered { continue }
		page := app.pages[source.product] or { continue }
		read := source.host.call(source.root, Operation{
			action:  'vroom.route'
			request: {
				'product': json2.Any(source.product)
			}
		}) or { json2.Any(false) }
		if read != json2.Any(true) {
			page.close()
			denied = true
		}
	}
	if denied { return error('Product page unavailable') }
}

fn (source MapSource) can_submit_page() bool {
	access := source.host.call(source.root, Operation{
		action:  'vroom.page.check'
		request: {
			'product': json2.Any(source.product)
		}
	}) or { return false }
	return access == json2.Any(true)
}

fn (app ProductPages) submit_form(request map[string]json2.Any) !json2.Any {
	product := str_field(request, 'product')
	args := field(request, 'args')
	if request.len != 3 || args !is map[string]json2.Any { return error('Review unavailable') }
	page := app.pages[product] or { return error('Review unavailable') }
	for source in app.session.sources {
		if source.product != product || !page.matches(source.root, product, source.host.user) {
			continue
		}
		page.submit(args.as_map(), source.can_submit_page) or { return error('Review unavailable') }
		return json2.Any(true)
	}
	return error('Review unavailable')
}

fn (app ProductPages) handle(request map[string]json2.Any) !json2.Any {
	if str_field(request, 'tool') == 'page.submit' { return app.submit_form(request)! }
	if str_field(request, 'tool') != 'map.view' { return app.handler.handle(request)! }
	result := app.handler.handle(request) or {
		app.recheck_viewers([])!
		return err
	}
	mut view := result.as_map().clone()
	mut cards := field(view, 'products').as_array().clone()
	if cards.len != app.session.sources.len { return error('Product page unavailable') }
	mut frames := map[int]roomplugins.ProductFrame{}
	for i, source in app.session.sources {
		page := app.pages[source.product] or { continue }
		card := cards[i].as_map()
		permissions := string_list(card, 'permissions')
		bound := source.product == str_field(card, 'id') && page.matches(source.root, source.product, source.host.user)
		if !contracts.product_page_access(bound, source.host.user == str_field(card, 'user'),
			'map.view' in permissions, 'vroom.read' in permissions) {
			page.close()
			continue
		}
		frame := page.render_for('vroom.write' in permissions) or { continue }
		frames[i] = frame
	}
	// A callback on another product may outlive any original grant.
	if frames.len > 0 { app.recheck_viewers(frames.keys())! }
	for i, frame in frames {
		parts := frame.release() or { continue }
		mut card := cards[i].as_map().clone()
		mut merged := []json2.Any{}
		if summary := card['pageComponents'] {
			if summary !is []json2.Any { return error('Product page unavailable') }
			merged << summary.as_array()
		}
		for part in parts {
			// The native summary has its own grant and preference checks.
			if str_field(part.as_map(), 'plugin') != 'pi.context' { merged << part }
		}
		if merged.len > 0 { card['pageComponents'] = merged }
		cards[i] = card
	}
	view['products'] = cards
	return view
}

fn serve_product_pages(session MapSession, handler canvas.Handler, pages []roomplugins.ProductPage, control ?canvas.Lifecycle) ! {
	if pages.len == 0 { return serve_map_endpoints(session, handler, control) }
	app := bind_map_pages(session, handler, pages)!
	defer { app.close() }
	serve_map_endpoints(session, app, control)!
}

// Use the same signed-in launcher, private browser pairing, link routing
// and optional worker supervisor as the CLI.
pub fn serve_map_pages(root string, path string, pages []roomplugins.ProductPage) ! {
	defer {
		for page in pages { page.close() }
	}
	plugins := configured_plugins()!
	session := map_session(root, harness_host(path), os.getenv('HASHISH_MAP_PORTFOLIO'))!.configured(plugins.settings)
	if inbox := worker_inbox() {
		return serve_worker_map(session, none, inbox, pages)
	}
	serve_product_pages(session, session, pages, none)!
}
