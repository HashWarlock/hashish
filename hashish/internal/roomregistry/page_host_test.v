module roomregistry

import json2
import os
import time

struct TabCase {
	kind  string
	mode  string
	asked string
	face  string
	scope string
}

struct EmbeddedCase {
	placement string
	part      string
	face      string
	locked    bool
}

struct HostFixture {
	revision    string
	checks      []string
	tabs        []TabCase
	parts       []EmbeddedCase
	corrections []int
	renders     []int
}

@[heap]
struct PageLab {
mut:
	mode           string
	placement      string
	grant          bool   = true
	reader         i64    = 1
	version        i64    = 1
	parent         string = 'pi'
	hide_child     bool
	invoke         bool = true
	invoke_version i64  = 1
}

fn (lab &PageLab) authorize(q Check) Grant {
	generation := match q.action {
		'read' { lab.reader }
		'invoke' { lab.invoke_version }
		else { i64(1) }
	}
	return Grant{true, lab.grant, q.action != 'invoke' || lab.invoke, generation, time.now().unix_milli() + 60000}
}

fn (lab &PageLab) registry() !Registry {
	return open('sha256:' + 'e'.repeat(64), 'orders', '00000000-0000-0000-0000-000000000002',
		.page_apps, lab.authorize)
}

fn (lab &PageLab) locate(t PageTarget) PageRead {
	if t.workspace == 'pending' { return PageRead{ state: 'loading' } }
	if t.workspace == 'lost' || (lab.hide_child && t.kind == 'thing') { return PageRead{} }
	state := if lab.mode in ['failed', 'loading', 'unavailable'] { lab.mode } else { 'ready' }
	mut rows := []PageRow{}
	if t.workspace != lab.parent { rows << PageRow{ workspace: lab.parent } }
	rows << PageRow{ workspace: t.workspace }
	mut own := []PageView{}
	if lab.mode != 'empty' { own << PageView{ id: 'acme.probe', nests: lab.mode != 'outer' } }
	return PageRead{
		state:   state
		version: lab.version
		rows:    rows
		views:   PageViews{ own: own }
		parts:   PageParts{ bare: lab.placement == 'bare', status: true, settings: true, kept: 'profile' }
		message: 'Unable to open this item.'
	}
}

fn never_dispatch(_ PageFrame, _ Entry) !json2.Any {
	assert false, 'retired frame reached a callback'
	return json2.Any('')
}

fn test_tab_part_and_page_rendering_against_pi() ! {
	s := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-hosted-view.json').to_string()
	pi := json2.decode[HostFixture](s)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && pi.checks.len == 8
	assert pi.tabs.len == 48 && pi.parts.len == 24
	mut lab := &PageLab{}
	r := lab.registry()!
	defer { r.close() or {} }
	host := r.page_host(lab.locate)!
	defer { host.close() or {} }
	for row in pi.tabs {
		lab.mode = row.mode
		target := PageTarget{row.kind, 'lab', if row.kind == 'workspace' { '' } else { 'item' }}
		f := host.tab(target, row.asked, [])!
		assert f.display.kind == row.face && f.scope == row.scope
		if row.face == 'failed' {
			assert f.display.message == 'Unable to open this item.'
		}
		if row.face in ['failed', 'unavailable', 'loading'] {
			assert f.mount == '' && f.target == PageTarget{} && f.scope == ''
			if _ := host.draw(f, never_dispatch) {
				assert false
			}
		}
	}
	item := PageTarget{'thing', 'lab', 'one'}
	for row in pi.parts {
		lab.mode = row.placement
		lab.placement = row.placement
		f := host.part(item, row.part, true)!
		assert f.display.kind == row.face && f.display.locked == row.locked
		assert (f.display.kept == 'profile') == (f.display.kind == 'part')
	}
	lab.mode = 'ready'
	r.register(Owner{'tools', ''}, [Item{ key: 'acme.app', reference: 'orders' }])!
	mut count := 0
	mut changes := []int{}
	path := '/w/pi/lab/-/bad?app=acme.app'
	assert host.page(path, '', false)!.display.kind == 'app'
	for address in ['/w/pi/pending', path, path] {
		f := host.page(address, '', false)!
		assert f.display.id == 'acme.app'
		next := host.repair(f, true, [])!
		if next != '' {
			assert next == '/w/pi/lab?app=acme.app'
			count++
		}
		changes << count
	}
	assert changes == pi.corrections
	mut renders := []int{}
	count = 0
	for address in ['/?app=acme.app', '/?app=acme.app', '/w/pi?app=acme.app'] {
		view := host.page(address, '', false)!
		if view.redraw { count++ }
		renders << count
	}
	assert renders == pi.renders
	println('PASS 48 tab decisions, 24 embedded parts, deferred corrections and redraws from Pi components')
}

fn test_embedded_component_piece_scope_and_refusals() ! {
	mut lab := &PageLab{}
	r := lab.registry()!
	defer { r.close() or {} }
	h := r.page_host(lab.locate)!
	other := r.page_host(lab.locate)!
	one := PageTarget{'thing', 'lab', 'one'}
	two := PageTarget{'thing', 'lab', 'two'}
	first := h.part(one, 'acme.probe', false)!
	moved := h.move_part(first, ['detail'])!
	assert moved.display.piece == ['detail']
	assert h.part(one, 'acme.probe', false)!.display.piece == ['detail']
	if _ := h.step(moved, [], true) {
		assert false
	}
	second := h.part(two, 'acme.probe', false)!
	assert second.display.piece.len == 0 && second.mount != first.mount
	if _ := h.move_part(first, ['leak']) {
		assert false
	}
	if _ := other.draw(second, never_dispatch) {
		assert false
	}
	assert h.move_part(second, ['detail'])!.display.piece == ['detail']
	lab.version++
	assert h.part(two, 'acme.probe', false)!.display.piece.len == 0
	lab.mode = 'empty'
	settings := h.tab(one, '', [])!
	assert settings.display.kind == 'settings'
	assert h.tab(two, '', [])!.mount != settings.mount
	lab.mode = 'ready'
	a := h.tab(one, 'acme.probe', [])!
	b := other.tab(two, 'acme.probe', [])!
	assert a.scope == b.scope && a.mount != b.mount
	assert h.draw(a, fn (f PageFrame, _ Entry) !json2.Any {
		return json2.Any(f.target.id)
	})!.str() == 'one'
	if _ := h.draw(a, fn [mut lab] (_ PageFrame, _ Entry) !json2.Any {
		lab.hide_child = true
		return json2.Any('private')
	}) {
		assert false
	}
	if _ := h.draw(a, never_dispatch) {
		assert false
	}
	lab.hide_child = false
	if _ := h.draw(a, never_dispatch) {
		assert false
	}
	again := h.tab(one, 'acme.probe', [])!
	assert again.redraw
	lab.hide_child = true
	if _ := h.draw(again, never_dispatch) {
		assert false
	}
	lab.hide_child = false
	if _ := h.draw(again, never_dispatch) {
		assert false
	}
	h.close()!
	other.close()!
	println('PASS per-target Settings, independent command scopes, local part navigation, stale and revoked draws')
}

fn test_move_revoke_and_replacement_during_draw() ! {
	mut lab := &PageLab{}
	r := lab.registry()!
	defer { r.close() or {} }
	item := Item{ key: 'acme.app', reference: 'one' }
	current := r.register(Owner{'tools', ''}, [item])!
	h := r.page_host(lab.locate)!
	address := '/w/pi/lab/-/inbox?app=acme.app'
	view := h.page(address, '', false)!
	held := h.page('/w/pi/pending', '', false)!
	assert held.held == 'last'
	if _ := h.step(held, [], false) {
		assert false
	}
	assert h.step(held, ['open'], true)! == '/w/pi/lab/-/open?app=acme.app'
	if _ := h.draw(view, never_dispatch) {
		assert false
	}
	other := r.register(Owner{'extra', ''}, [Item{ key: 'acme.other', reference: 'more' }])!
	assert h.page('/w/pi/pending', '', false)!.held == 'registry'
	fresh := current.replace([Item{ ...item, reference: 'two' }])!
	rebound := h.page('/w/pi/pending', '', false)!
	assert rebound.held == 'replacement' && rebound.redraw
	assert h.draw(rebound, fn (_ PageFrame, e Entry) !json2.Any {
		return json2.Any(e.item.reference)
	})!.str() == 'two'
	if _ := h.draw(rebound, fn [fresh] (_ PageFrame, _ Entry) !json2.Any {
		fresh.remove()!
		return json2.Any('private')
	}) {
		assert false
	}
	assert h.page('/w/pi/pending', '', false)!.display.kind == 'loading'
	lab.parent = 'new'
	moved := h.page(address, '', false)!
	assert moved.display.replacement == '/w/new/lab'
	if _ := h.correction(moved, '/w/pi') {
		assert false
	}
	assert h.correction(moved, address + '&modal=acme.change')! == '/w/new/lab?modal=acme.change'
	lab.reader++
	assert h.page(address, '', false)!.display.kind == 'unavailable'
	lab.parent = 'pi'
	other.remove()!
	app := r.register(Owner{'tools', ''}, [item])!
	child := '/w/pi/lab/t/one/-/private?app=acme.app'
	opened := h.page(child, '', false)!
	assert opened.display.kind == 'app'
	lab.hide_child = true
	up := h.page(child, '', false)!
	assert up.display.replacement == '/w/pi/lab?app=acme.app'
	assert up.target == PageTarget{} && up.display.piece.len == 0
	lab.hide_child = false
	if _ := h.correction(up, child) {
		assert false
	}
	restored := h.page(child, '', false)!
	if _ := h.draw(restored, fn [mut lab] (_ PageFrame, _ Entry) !json2.Any {
		lab.grant = false
		return json2.Any('private')
	}) {
		assert false
	}
	lab.grant = true
	if _ := h.draw(restored, never_dispatch) {
		assert false
	}
	lab.grant = false
	if _ := h.page(address, '', false) {
		assert false
	}
	lab.grant = true
	if _ := h.draw(restored, never_dispatch) {
		assert false
	}
	app.remove()!
	h.close()!
	println('PASS live replacement, held-page navigation, removal during draw, Back, grant changes and ancestor recovery')
}

fn test_page_host_timings() ! {
	if os.getenv('HASHISH_PAGE_BENCH') != '1' { return }
	lab := &PageLab{}
	r := lab.registry()!
	defer { r.close() or {} }
	for i in 0 .. 24 {
		r.register(Owner{'owner' + i.str(), ''}, [Item{ key: 'acme.app' + i.str(), reference: 'orders' }])!
	}
	host := r.page_host(lab.locate)!
	defer { host.close() or {} }
	url := '/w/pi/lab/t/orders/-/item/2?app=acme.app7&modal=acme.note/edit'
	mut codec := []i64{}
	mut pages := []i64{}
	mut draws := []i64{}
	mut held := []i64{}
	for i in 0 .. 330 {
		mut sw := time.new_stopwatch()
		link := page_link(url)
		assert link.route.address()! == link.page
		parse := sw.elapsed().nanoseconds()
		sw.restart()
		frame := host.page(url, '', false)!
		assert frame.display.id == 'acme.app7'
		show := sw.elapsed().nanoseconds()
		sw.restart()
		value := host.draw(frame, fn (f PageFrame, e Entry) !json2.Any {
			return json2.Any(f.target.id + e.item.key)
		})!
		assert value.str() == 'ordersacme.app7'
		dispatch := sw.elapsed().nanoseconds()
		sw.restart()
		wait := host.page('/w/pi/pending', '', false)!
		assert wait.held == 'last'
		retain := sw.elapsed().nanoseconds()
		if i < 30 { continue }
		codec << parse
		pages << show
		draws << dispatch
		held << retain
	}
	println(json2.encode({
		'codec': codec.map(json2.Any(it))
		'page':  pages.map(json2.Any(it))
		'draw':  draws.map(json2.Any(it))
		'held':  held.map(json2.Any(it))
	}))
}

fn test_live_invocation_checks_straddle_the_render() ! {
	mut lab := &PageLab{}
	r := lab.registry()!
	defer { r.close() or {} }
	r.register(Owner{'tools', ''}, [Item{ key: 'acme.app', reference: 'host' }])!
	host := r.page_host(lab.locate)!
	address := '/w/pi/lab?app=acme.app'
	first := host.page(address, '', false)!
	lab.invoke = false
	if _ := host.draw(first, never_dispatch) {
		assert false
	}
	lab.invoke = true
	if _ := host.draw(first, never_dispatch) {
		assert false
	}
	second := host.page(address, '', false)!
	if _ := host.draw(second, fn [mut lab] (_ PageFrame, _ Entry) !json2.Any {
		lab.invoke_version++
		return json2.Any('expired')
	}) {
		assert false
	}
	third := host.page(address, '', false)!
	if _ := host.draw(third, fn [mut lab] (_ PageFrame, _ Entry) !json2.Any {
		lab.invoke = false
		return json2.Any('withdrawn')
	}) {
		assert false
	}
	lab.invoke = true
	final_frame := host.page(address, '', false)!
	assert host.draw(final_frame, fn (_ PageFrame, e Entry) !json2.Any {
		return json2.Any(e.item.reference)
	})!.str() == 'host'
	host.close()!
	println('PASS denied invocation, grant change during draw, revocation and fresh recovery')
}
