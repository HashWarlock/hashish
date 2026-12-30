module roomregistry

// The DOM adapter supplies resolved, serialized absolute URLs. Do not
// decode a delimiter before comparing the exact origin and path prefix.
// Pi web/links.ts (MIT, docs/vroom/PI-LICENSE).
import hashish.internal.contracts
import hashish.internal.roombridge

pub struct PageClick {
pub:
	cancelable bool = true
	prevented  bool
	button     int
	modified   bool
	anchor     bool = true
	download   bool
	window     string
	editable   bool
	reactivate bool
	sheet      bool
}

fn (event PageClick) plain(fragment bool) bool {
	return contracts.page_link_click(event.cancelable, event.prevented, event.button == 0,
		event.modified, event.anchor, event.download, event.window.to_lower() in ['', '_self'],
		event.editable, fragment)
}

fn under_link(url string, prefix string) bool {
	if prefix == '' || !url.starts_with(prefix) { return false }
	return url.len == prefix.len || url[prefix.len] in [47, 63]
}

fn own_address(url string, origin string, base string, here string) string {
	if url.len > page_limit + 2560 || url.contains('\\') || !local_page(here) { return '' }
	u := url.all_before('#')
	web := u.starts_with('https://') || u.starts_with('http://')
	which := contracts.page_link_origin(web, under_link(u, origin), base != '', under_link(u, base))
	if which == 0 { return '' }
	path := if which == 1 { u[origin.len..] } else { u[base.len..] }
	address := if path == '' || path.starts_with('?') { '/' + path } else { path }
	link := page_link(address)
	if !contracts.page_link_address(local_page(address), link.route.kind != 'unknown',
		link.page != address, link.page == page_link(here).page) {
		return ''
	}
	return address
}

fn reactivates(marked bool, here string, address string) bool {
	from := page_link(here)
	to := page_link(address)
	a := from.route
	b := to.route
	return contracts.page_link_reactivate(marked, from.page == here, here == address,
		to.page == address && b.kind == 'at' && a.kind == 'target', a.target == b.target,
		a.face.kind in ['app', 'view'] && a.face == b.face, a.piece == b.piece)
}

// Origin and here are the host's document location, never anchor fields.
// A page action may only name the current source. The destination is
// authorized on arrival by PageHost.page. Never fall through on a stale
// handler error. Only an explicit browser result defers to the browser.
pub fn (links PageLinks) follow(origin string, here string, href string, click PageClick) !PageMove {
	if !roombridge.valid_origin(origin) || !local_page(here) { return error(refused) }
	mut doc := links.doc
	doc.enter()!
	defer { doc.leave() }
	lease := doc.begin()!
	before := doc.check(links.frame, false)!
	current := page_link(here)
	if current.page != before.address || before.address == '' { return error(refused) }
	base := links.base(lease)!
	browser := PageMove{ kind: 'browser' }
	if !click.plain(href.contains('#') && href.all_before('#') == origin + here) { return browser }
	address := own_address(href, origin, base, here)
	if address == '' { return browser }
	if reactivates(click.reactivate, here, address) {
		return PageMove{ kind: 'reactivate', path: here }
	}
	next := page_link(address)
	modal := current.modal
	same := current.page == next.page && modal.kind != 'none'
	if same && next.modal.kind == 'none' { return PageMove{ kind: 'close', path: next.page } }
	section := same && modal.kind == 'modal-route' && modal.id == next.modal.id
	step := contracts.page_link_step(true, false, section, click.sheet)
	return PageMove{ kind: if step == 2 { 'push' } else { 'replace' }, path: address }
}
