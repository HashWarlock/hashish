module roomregistry

import hashish.internal.roombridge
import json2
import os
import time

struct WebAddress {
	url    string
	origin string
	base   string
	here   string
	answer string
}

struct LinkArrival {
	target  PageTarget
	to      PageDestination
	drawing string
	path    string
}

struct LinkBaseCase {
	base   string
	path   string
	answer string
}

struct LinkScreen {
	here    string
	address string
	answer  bool
}

struct LinkMoveCase {
	before  string
	rows    []PageRow
	target  PageTarget
	to      PageDestination
	sheet   bool
	replace bool
	href    string
	step    string
	path    string
	read    []PageRow
	after   string
	shown   string
}

struct MoveChecks {
	checks []string
	moves  []LinkMoveCase
}

struct LinkChecks {
	revision  string
	checks    []string
	addresses []WebAddress
	arrivals  []LinkArrival
	hrefs     []LinkBaseCase
	screens   []LinkScreen
	views     MoveChecks
}

fn test_all_pinned_frame_links() ! {
	data := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-frame-links.json').to_string()
	pi := json2.decode[LinkChecks](data)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.checks.len == 47 && pi.addresses.len == 42 && pi.arrivals.len == 12
	assert pi.hrefs.len == 45 && pi.screens.len == 27
	for row in pi.addresses {
		assert own_address(row.url, row.origin, row.base, row.here) == row.answer, row.url
	}
	for row in pi.arrivals {
		assert row.to.arrival(row.target, row.drawing)!.address()! == row.path
	}
	for row in pi.hrefs {
		assert based_path(row.base, row.path) == row.answer
	}
	for row in pi.screens {
		assert reactivates(true, row.here, row.address) == row.answer
		assert !reactivates(false, row.here, row.address)
	}
	assert pi.views.checks.len == 10 && pi.views.moves.len == 18
	mut site := &LinkSite{}
	reg := site.registry()!
	defer { reg.close() or {} }
	reg.register(Owner{ plugin: 'roam-test-app' }, [
		Item{ key: 'roam-test-app.app', reference: 'app' },
		Item{ key: 'roam-test-app.global', reference: 'global' },
		Item{ key: 'roam-test-app.nested', reference: 'nested', app: AppOptions{ settings: true, piece: ['settings'] } },
	])!
	for row in pi.views.moves {
		site.rows = row.rows.clone()
		host := reg.page_host(site.locate)!
		frame := host.page(row.before, '', false)!
		links := host.links(frame)!
		before := site.calls
		assert links.href(row.target, row.to)! == row.href
		assert site.calls == before
		move := links.move(row.target, row.to, PageOptions{ sheet: row.sheet, replace: row.replace })!
		assert move.kind == row.step && move.path == row.path, row.path
		assert site.calls == before + 1 && site.last == frame.target
		site.rows = row.read.clone()
		first := host.page(move.path, '', false)!
		after := if first.display.kind == 'replace' {
			host.correction(first, move.path)!
		} else {
			move.path
		}
		assert after == row.after, row.after
		assert host.page(after, '', false)!.display.kind == row.shown
		host.close()!
	}
	println('PASS 47 Pi link/destination tests, 42 addresses, 12 arrivals, 45 hrefs, 27 screen pairs, 10 view-host tests and 18 moves')
}

const bridge_origin = 'https://shell.test'
const link_origin = 'https://pi.test'
const link_prefix = 'https://shell.test/pi/acme/p1'
const link_source = '/w/work?app=lab.app'
const link_user = 'sha256:' + 'a'.repeat(64)
const link_room = '00000000-0000-0000-0000-000000000002'

@[heap]
struct LinkSite {
mut:
	rows      []PageRow = [PageRow{ workspace: 'work', app: 'lab.app' }]
	calls     int
	last      PageTarget
	approved  bool = true
	active    bool = true
	visible   bool = true
	connected bool = true
	version   i64  = 1
}

fn (s &LinkSite) registry() !Registry {
	return open(link_user, 'orders', link_room, .page_apps, fn [s] (q Check) Grant {
		return Grant{true, s.active, q.action != 'invoke' || s.approved, 1, time.now().unix_milli() + 60000}
	})
}

fn (mut s LinkSite) locate(t PageTarget) PageRead {
	s.calls++
	s.last = t
	if !s.visible || s.rows.len == 0 { return PageRead{} }
	return PageRead{
		state:   'ready'
		rows:    s.rows
		version: s.version
		views:   PageViews{
			own: [PageView{ id: 'roam-test-app.child', nests: true },
				PageView{ id: 'roam-test-app.wide', nests: true }]
		}
	}
}

fn (s &LinkSite) connect(user string, product string, room string) !roombridge.Page {
	p := roombridge.new_page(roombridge.Binding{
		principal: user
		product:   product
		room:      room
		origin:    bridge_origin
		authorize: fn [s] (_ string, _ string, _ string, _ string) i64 {
			if !s.connected { return 0 }
			return time.now().unix_milli() + 60000
		}
	})!
	p.arrive('system')!
	return p
}

fn metrics_message(seq int, prefix string, hello bool) string {
	envelope := if hello {
		'"kind":"hello","capabilities":["route","signIn"]'
	} else {
		'"kind":"values"'
	}
	base := if prefix != '' { ',"linkBase":"' + prefix + '"' } else { '' }
	return '{"channel":"pi-host","message":{"version":1,' + envelope + ',"sequence":' + seq.str() +
		',"values":{"insets":{"top":0,"bottom":0,"left":0,"right":0},"regions":[],"titlebarArea":{"x":0,"y":0,"width":0,"height":0}' + base + '}}}'
}

fn ready_links(p roombridge.Page) ! {
	assert p.receive(bridge_origin, true, metrics_message(1, link_prefix + '/', true))!.status == 'take'
	assert p.frame(true)! == ''
	assert p.frame(true)!.contains('ready')
}

fn test_framed_links_scope_expiry_and_reconnect() ! {
	mut s := &LinkSite{}
	reg := s.registry()!
	defer { reg.close() or {} }
	handler := reg.register(Owner{ plugin: 'lab' }, [Item{ key: 'lab.app', reference: 'main' }])!
	h := reg.page_host(s.locate)!
	frame := h.page(link_source + '&transient=private', '', false)!
	for wrong in [s.connect('sha256:' + 'b'.repeat(64), 'orders', link_room)!,
		s.connect(link_user, 'billing', link_room)!,
		s.connect(link_user, 'orders', '00000000-0000-0000-0000-000000000003')!] {
		ready_links(wrong)!
		if _ := h.framed_links(frame, wrong) {
			assert false
		}
		wrong.close()
	}
	p := s.connect(link_user, 'orders', link_room)!
	if _ := h.framed_links(frame, p) {
		assert false
	}
	greet := metrics_message(1, link_prefix, true)
	assert p.receive(bridge_origin, false, greet)!.status == 'ignore'
	assert p.receive(link_origin, true, greet)!.status == 'ignore'
	for bad in ['https://foreign.test', 'https://shell.test.evil/x', bridge_origin + '/%2e%2e%2fy',
		bridge_origin + '/%00', link_prefix + '?a'] {
		assert p.receive(bridge_origin, true, metrics_message(1, bad, true))!.status == 'report'
	}
	assert p.receive(bridge_origin, true, greet)!.status == 'take'
	assert p.frame(true)! == ''
	if _ := h.framed_links(frame, p) {
		assert false
	}
	assert p.frame(true)!.contains('ready')
	links := h.framed_links(frame, p)!
	assert links.home('', [])! == link_prefix
	assert links.modal('lab.me', ['abc'])! == link_prefix + link_source + '&modal=lab.me/abc'
	before := s.calls
	mut timer := time.new_stopwatch()
	for i in 0 .. 50 {
		to := PageTarget{ kind: 'workspace', workspace: 'id' + i.str() }
		assert links.href(to, PageDestination{})! == link_prefix + '/at/w/id' + i.str() + '?from=lab.app'
	}
	assert s.calls == before
	println('PASS 50 framed hrefs, 0 target reads, ' + timer.elapsed().microseconds().str() + ' us')
	assert p.receive(bridge_origin, true, metrics_message(2, link_prefix, false))!.status == 'take'
	assert p.receive(bridge_origin, true, metrics_message(1, '', false))!.status == 'ignore'
	assert links.home('', [])! == link_prefix
	assert p.receive(bridge_origin, true, metrics_message(3, '', false))!.status == 'take'
	assert h.framed_links(frame, p)!.home('', [])! == '/'
	assert p.receive(bridge_origin, true, metrics_message(4, link_prefix, false))!.status == 'take'
	if _ := links.home('', []) {
		assert false
	}
	prior := h.framed_links(frame, p)!
	p.leave(false)!
	p.arrive('system')!
	assert p.receive(bridge_origin, true, metrics_message(1, bridge_origin + '/old', true))!.status == 'ignore'
	assert p.frame(true)! == ''
	assert p.frame(true)!.contains('"sequence":4')
	if _ := prior.move(frame.target, PageDestination{}, PageOptions{}) {
		assert false
	}
	next := h.framed_links(frame, p)!
	assert next.home('', [])! == link_prefix
	s.connected = false
	if _ := next.home('', []) {
		assert false
	}
	s.connected = true
	if _ := h.framed_links(frame, p) {
		assert false
	}
	fresh := s.connect(link_user, 'orders', link_room)!
	ready_links(fresh)!
	new_links := h.framed_links(frame, fresh)!
	assert fresh.leave(true)!.contains('signedOut')
	if _ := new_links.home('', []) {
		assert false
	}
	local := h.links(frame)!
	s.approved = false
	if _ := local.href(frame.target, PageDestination{}) {
		assert false
	}
	s.approved = true
	if _ := local.home('', []) {
		assert false
	}
	recovered := h.links(h.page(link_source, '', false)!)!
	assert recovered.home('', [])! == '/'
	handler.remove()!
	if _ := recovered.home('', []) {
		assert false
	}
	if _ := local.home('', []) {
		assert false
	}
	if _ := local.move(frame.target, PageDestination{}, PageOptions{}) {
		assert false
	}
	assert h.page(link_source, '', false)!.display.kind == 'replace'
	h.close()!
	println('PASS bridge source, origin, frame readiness, scoped grants, prefix, reconnect, revocation, sign-out and removal')
}

fn test_intercept_authorized_actions_only() ! {
	mut site := &LinkSite{}
	reg := site.registry()!
	defer { reg.close() or {} }
	reg.register(Owner{ plugin: 'lab' }, [Item{ key: 'lab.app', reference: 'main' }])!
	h := reg.page_host(site.locate)!
	frame := h.page(link_source, '', false)!
	p := site.connect(link_user, 'orders', link_room)!
	ready_links(p)!
	links := h.framed_links(frame, p)!
	target := PageTarget{ kind: 'workspace', workspace: 'work' }
	options := PageDestination{ kind: 'settings' }
	for replace in [false, true] {
		local := links.move(target, options, PageOptions{ provider: true, replace: replace })!
		assert local.kind == 'open' && local.path == '' && local.target == target && local.destination == options
	}
	assert links.move(target, PageDestination{ kind: 'app', id: 'held.new' }, PageOptions{})!.path == '/at/w/work?app=held.new'
	assert links.move(target, PageDestination{}, PageOptions{})!.path == link_source
	assert links.move(target, PageDestination{}, PageOptions{ sheet: true })!.kind == 'replace'
	for bad in [PageDestination{ kind: 'other' }, PageDestination{ kind: 'app' },
		PageDestination{ id: 'lab.app' }, PageDestination{ kind: 'piece', piece: ['..'] },
		PageDestination{ kind: 'settings', piece: ['a'] }] {
		if _ := links.move(target, bad, PageOptions{ provider: true }) {
			assert false
		}
	}
	address := links.href(target, PageDestination{ kind: 'app', id: 'lab.app' })!
	for c in [PageClick{ cancelable: false }, PageClick{ prevented: true }, PageClick{ button: 1 },
		PageClick{ modified: true }, PageClick{ anchor: false }, PageClick{ download: true },
		PageClick{ window: '_top' }, PageClick{ editable: true }] {
		assert links.follow(link_origin, link_source, address, c)!.kind == 'browser'
	}
	for bad in [link_origin + link_source + '#top', link_origin + '.test/w/a',
		link_origin + '@other.test/w/a', link_prefix + 'x/w/else', link_prefix + '//other.test/w/a',
		link_prefix + '/fonts/abc', link_origin + '/x/plugin/save', 'javascript:alert(0)',
		'blob:' + link_origin + '/w/work', 'https://other.test/w/work'] {
		assert links.follow(link_origin, link_source, bad, PageClick{})!.kind == 'browser'
	}
	if _ := links.follow(link_origin, '/w/new', address, PageClick{}) {
		assert false
	}
	assert links.follow(link_origin, link_source, address, PageClick{ window: '_SELF' })!.kind == 'push'
	assert links.follow(link_origin, link_source, address, PageClick{ reactivate: true })!.kind == 'reactivate'
	assert links.follow(link_origin, link_source, address, PageClick{ sheet: true })!.kind == 'replace'
	modal := link_source + '&modal=lab.me/info'
	assert links.follow(link_origin, modal, links.modal('lab.me', ['plan'])!, PageClick{})!.kind == 'replace'
	assert links.follow(link_origin, modal, link_origin + link_source, PageClick{})!.kind == 'close'
	assert links.follow(link_origin, modal, address, PageClick{ reactivate: true })!.kind == 'push'
	next_frame := h.page(link_source, '', false)!
	if _ := links.follow(link_origin, link_source, address, PageClick{}) {
		assert false
	}
	fresh := h.links(next_frame)!
	site.visible = false
	if _ := fresh.move(target, options, PageOptions{}) {
		assert false
	}
	site.visible = true
	if _ := fresh.move(target, options, PageOptions{}) {
		assert false
	}
	last := h.links(h.page(link_source, '', false)!)!
	site.version++
	if _ := last.follow(link_origin, link_source, address, PageClick{}) {
		assert false
	}
	h.close()!
	println('PASS provider, sheet, click exclusions, reactivation, modals, retired frames and source revocation')
}

fn test_list_one_authorized_frame() ! {
	mut s := &LinkSite{}
	reg := s.registry()!
	defer { reg.close() or {} }
	reg.register(Owner{ plugin: 'lab' }, [Item{ key: 'lab.app', reference: 'main' }])!
	h := reg.page_host(s.locate)!
	defer { h.close() or {} }
	frame := h.page(link_source, '', false)!
	p := s.connect(link_user, 'orders', link_room)!
	ready_links(p)!
	links := h.framed_links(frame, p)!
	targets := []PageTarget{len: 50, init: PageTarget{ kind: 'thing', workspace: 'work', id: 'task-' + index.str() }}
	dest := PageDestination{ kind: 'piece', piece: ['details'] }
	count := s.calls
	if _ := links.hrefs([targets[0], PageTarget{}, targets[1]], dest) {
		assert false
	}
	assert links.hrefs([], dest)!.len == 0
	mut timer := time.new_stopwatch()
	rounds := if os.getenv('HASHISH_LINK_BENCH') == '1' { 110 } else { 1 }
	for i in 0 .. rounds {
		timer.restart()
		mut individual := []string{cap: targets.len}
		for t in targets { individual << links.href(t, dest)! }
		single := timer.elapsed().nanoseconds()
		timer.restart()
		batch := links.hrefs(targets, dest)!
		elapsed := timer.elapsed().nanoseconds()
		assert batch == individual && batch.len == 50
		if i >= 10 { println('TIMING ' + single.str() + ' ' + elapsed.str()) }
	}
	assert s.calls == count
	p.leave(false)!
	if _ := links.hrefs(targets, dest) {
		assert false
	}
	println('PASS 50 single and batched links agree, zero destination reads, no partial output or delivery after disconnect')
}
