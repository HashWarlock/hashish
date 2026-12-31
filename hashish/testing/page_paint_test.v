module testing

import hashish.internal.roomregistry
import json2
import time

const test_drawing_app = 'roam-test-app.app'
const test_drawing_gear = 'roam-test-app.global'
const test_drawing_inner = 'roam-test-app.nested'

@[heap]
struct PaintWorld {
mut:
	guest     bool
	hidden    string
	requested []string
	painted   []roomregistry.PageProps
	change    fn () = fn () {}
}

fn (mut m PaintWorld) locate(t roomregistry.PageTarget) roomregistry.PageRead {
	m.requested << t.workspace
	if t.workspace == m.hidden || (m.hidden != '' && m.hidden == t.id) || t.workspace == 'secret' || t.id == 'blocked' {
		return roomregistry.PageRead{}
	}
	mut path := [roomregistry.PageRow{ workspace: 'pi' }]
	if t.workspace != 'pi' { path << roomregistry.PageRow{'a', test_drawing_app} }
	if t.workspace in ['nested', 'm'] { path << roomregistry.PageRow{'nested', test_drawing_inner} }
	if t.workspace !in ['pi', 'a', 'nested'] {
		path << roomregistry.PageRow{ workspace: t.workspace }
	}
	mut inert := []string{}
	if m.guest { inert = path.filter(it.workspace in ['pi', 'a']).map(it.workspace) }
	mut views := roomregistry.PageViews{}
	if t.kind == 'workspace' {
		views = roomregistry.PageViews{
			kind: if t.workspace == 'c' { 'test.kids' } else { 'test.place' }
			own:  [roomregistry.PageView{ id: 'roam-test-app.child', nests: true },
				roomregistry.PageView{ id: 'roam-test-app.tabs', nests: true },
				roomregistry.PageView{ id: 'roam-test-app.solo' }]
			wide: [roomregistry.PageView{ id: 'roam-test-app.wide', nests: true },
				roomregistry.PageView{ id: 'roam-test-app.kids', nests: true, kinds: ['test.kids'] }]
		}
	} else if t.id != 'bare' {
		views = roomregistry.PageViews{ own: [roomregistry.PageView{ id: 'test.front', nests: true }] }
	}
	return roomregistry.PageRead{ state: 'ready', version: 1, rows: path, inert: inert, views: views }
}

fn (mut m PaintWorld) open() !(roomregistry.Registry, PageBinding) {
	r := roomregistry.open('sha256:' + 'b'.repeat(64), 'orders', '00000000-0000-0000-0000-000000000007',
		.page_apps, fn (_ roomregistry.Check) roomregistry.Grant {
			return roomregistry.Grant{true, true, true, 1, time.now().unix_milli() + 60000}
		})!
	r.register(roomregistry.Owner{'roam-test-app', ''}, [
		roomregistry.Item{ key: test_drawing_app, reference: 'catalog', app: roomregistry.AppOptions{ unlisted: true } },
		roomregistry.Item{ key: test_drawing_gear, reference: 'global' },
		roomregistry.Item{ key: test_drawing_inner, reference: 'nested', app: roomregistry.AppOptions{ unlisted: true } },
	])!
	return r, PageBinding(r.page_host(m.locate)!)
}

fn (mut m PaintWorld) component() PageComponent {
	return PageComponent{
		revision: 1
		parse:    fn (_ roomregistry.PageFrame, p []string) !roomregistry.PagePiece {
			if p == ['bad'] { return roomregistry.PagePiece{} }
			return roomregistry.PagePiece{ valid: true, value: p.join('/') }
		}
		render:   fn [mut m] (props roomregistry.PageProps, _ roomregistry.Entry) !json2.Any {
			m.change()
			m.painted << props
			return json2.Any(props.drawing)
		}
	}
}

fn paint_window(path string) !RecordedWindow {
	return recorded_window([PageLocation{ path: path, state: '{"n":1}' }], 0)
}

fn test_page_paint_history() ! {
	mut m := &PaintWorld{}
	r, h := m.open()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	start := '/w/pi/a/c/-/bad?app=' + test_drawing_app
	mut w := paint_window(start)!
	page := w.resolve_page(h, '', false)!
	one := w.paint_page(h, page, false, m.component())!
	assert one.redraw && w.calls().len == 0 && one.replacement == ''
	two := w.paint_page(h, page, true, m.component())!
	assert !two.redraw && one.mount == two.mount
	assert w.calls() == ['replaceState'] && w.entries().len == 1
	assert w.current()!.location == PageLocation{ path: '/w/pi/a/c?app=' + test_drawing_app, state: '{"n":1}' }
	again := w.resolve_page(h, '', false)!
	assert w.paint_page(h, again, true, m.component())!.mount == one.mount
	assert w.calls() == ['replaceState']
	for p in [['t2'], ['t2', 'p2']] {
		before := w.current()!
		frame := w.resolve_page(h, '', false)!
		next := h.step(frame, p, true)!
		w.apply_move(before, PageMove{ kind: 'push', path: next })!
	}
	assert w.current()!.location.path == '/w/pi/a/c/-/t2/p2?app=' + test_drawing_app
	w.traverse(-1, false)
	assert w.current()!.location.path == '/w/pi/a/c/-/t2?app=' + test_drawing_app
	w.traverse(-1, false)
	assert w.current()!.location.path == '/w/pi/a/c?app=' + test_drawing_app
	println('PASS current-only one-slot correction, retained state, inner navigation and two Back steps')
}

fn test_paint_guest_paths() ! {
	for guest in [false, true] {
		mut m := &PaintWorld{ guest: guest }
		r, h := m.open()!
		defer {
			h.close() or {}
			r.close() or {}
		}
		for wrong in ['/w/pi/c', '/w/pi/a/z/c', '/w/c', '/w/a/c', '/w/pi/c/t/plan?view=test.front'] {
			mut w := paint_window(wrong)!
			no := w.resolve_page(h, '', false)!
			assert no.display.kind == 'unavailable' && no.target.kind == ''
			assert w.current()!.location.path == wrong
			if _ := w.paint_page(h, no, true, m.component()) {
				assert false
			}
		}
		assert m.painted.len == 0
		m.requested.clear()
		mut w := paint_window('/w/pi/a/c')!
		frame := w.resolve_page(h, '', false)!
		out := w.paint_page(h, frame, true, m.component())!
		assert out.redraw && w.current()!.location.path == '/w/pi/a/c?app=' + test_drawing_app
		p := m.painted.last()
		assert p.path == ['pi', 'a', 'c'] && p.root == 'a' && p.focus.workspace == 'c'
		assert p.inert == if guest { ['pi', 'a'] } else { []string{} }
		assert m.requested.len > 0 && m.requested.all(it == 'c')
		if guest {
			m.guest = false
			assert w.paint_page(h, frame, true, m.component())!.redraw
			assert m.painted.last().inert.len == 0
			m.guest = true
			for at in ['/w/pi/a', '/w/pi/a/settings'] {
				assert h.page(at, '', false)!.display.kind == 'unavailable'
			}
		}
	}
	println('PASS wrong paths, inert root and parent, target-only lookups, guest metadata change and denied Settings')
}

fn test_page_paths_and_openers() ! {
	mut m := &PaintWorld{}
	r, h := m.open()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	for from, to in {
		'/w/pi/a/nested/m':                                            '/w/pi/a/nested/m?app=' + test_drawing_inner
		'/w/pi/a/c?app=gone.app':                                      '/w/pi/a/c?app=' + test_drawing_app
		'/w/pi/a/c?view=gone.view':                                    '/w/pi/a/c?view=roam-test-app.child'
		'/w/pi/a/c/-/t2':                                              '/w/pi/a/c/-/t2?app=' + test_drawing_app
		'/w/pi/a/settings/-/x?app=roam-test-app.app':                  '/w/pi/a/settings'
		'/w/pi/a/settings?view=roam-test-app.wide':                    '/w/pi/a/settings'
		'/w/pi/a/t/mine/-/second?view=pi.markdown-documents.document': '/w/pi/a/t/mine/-/second?view=test.front'
		'/at/w/a/t/bare/settings':                                     '/w/pi/a/t/bare/settings'
		'/w/pi/a/t/bare?view=missing.view':                            '/w/pi/a/t/bare/settings'
		'/w/pi/a':                                                     '/w/pi/a?app=' + test_drawing_app
		'/':                                                           '/?app=' + test_drawing_gear
		'/-/t2?app=gone.app':                                          '/-/t2?app=' + test_drawing_gear
	} {
		mut w := paint_window(from)!
		view := w.resolve_page(h, '', false)!
		assert w.current()!.location.path == to, from
		assert w.entries().len == 1 && w.calls() == ['replaceState']
		assert w.paint_page(h, view, true, m.component())!.mount > 0
		last := m.painted.last()
		if from == '/w/pi/a/nested/m' {
			assert last.root == 'nested' && last.focus.workspace == 'm'
		}
		if from == '/w/pi/a' {
			assert last.root == 'a' && last.focus.kind == ''
		}
		if from.starts_with('/-') {
			assert last.root == '' && last.focus.kind == '' && last.value == 't2'
		}
	}
	assert h.page('/w/pi/a/p/pat/settings', '', false)!.display.kind == 'unknown'
	assert h.page('/w/pi/a/t/blocked?view=test.front', '', false)!.display.kind == 'unavailable'
	assert h.page('/w/pi/a/t/blocked/settings', '', false)!.display.kind == 'unavailable'
	assert h.page('/w/pi/a/c?app=' + test_drawing_gear, '', false)!.display.root == ''
	assert h.page('/?app=' + test_drawing_gear, test_drawing_app, false)!.display.id == test_drawing_gear
	assert h.page('/', test_drawing_app, false)!.display.replacement == '/?app=' + test_drawing_app
	println('PASS nested and global apps, home preference, stale view, item and party Settings and in-place arrivals')
}

fn test_paint_revoked_target() ! {
	for tail in ['/c', '/p/pat', '/g/group', '/t/plan'] {
		mut m := &PaintWorld{}
		r, h := m.open()!
		defer {
			h.close() or {}
			r.close() or {}
		}
		start := '/w/pi/a' + tail
		mut w := paint_window(start + if tail == '/c' { '/settings' } else { '?view=test.front' })!
		view := w.resolve_page(h, '', false)!
		assert w.paint_page(h, view, true, m.component())!.redraw
		if tail == '/c' {
			w.push_state(start + '?app=' + test_drawing_app, 'null')!
			assert w.resolve_page(h, '', false)!.display.kind == 'app'
		}
		m.hidden = tail.all_after_last('/')
		w.resolve_page(h, '', false)!
		assert w.current()!.location.path == '/w/pi/a' + if tail == '/c' {
			'?app=' + test_drawing_app
		} else {
			''
		}
		if tail == '/c' {
			w.traverse(-1, false)
			w.resolve_page(h, '', false)!
			assert w.current()!.location.path == '/w/pi/a' && w.entries().len == 2
		}
	}
	println('PASS live workspace, person, group and item revocation, including Back to a revoked Settings entry')
}

fn test_sheet_entry_history() ! {
	mut m := &PaintWorld{}
	r, h := m.open()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	at := '/w/pi/a?view=roam-test-app.child'
	picked := '/w/pi/a/-/b?view=roam-test-app.child'
	mut w := paint_window(at)!
	page := w.resolve_page(h, '', false)!
	cmd := h.links(page)!.commands('https://test.example', fn (_ roomregistry.PageSubject) roomregistry.PageCommandGrant {
		return roomregistry.PageCommandGrant{ visible: true, generation: 1, expires_ms: time.now().unix_milli() + 60000 }
	})!
	sheets := cmd.sheets(fn (_ roomregistry.PageSubject) roomregistry.PageSettingsAccess {
		return roomregistry.PageSettingsAccess{ here: true, admitted: true }
	})!
	opts := roomregistry.PageSheetOptions{}
	original := w.current()!
	a := w.show_sheet(original, sheets, opts)!
	b := w.show_sheet(w.current()!, sheets, opts)!
	assert w.entries().len == 2 && b.active() && !a.active()
	if _ := w.show_sheet(original, sheets, opts) {
		assert false
	}
	if _ := w.pick_sheet(a, picked) {
		assert false
	}
	w.close_sheet(b)!
	assert w.entries().len == 2 && !b.active() && a.active()
	c := w.show_sheet(w.current()!, sheets, opts)!
	w.traverse(-1, false)
	assert !a.active() && !c.active() && w.current()! == original
	w.traverse(1, false)
	assert !a.active() && !c.active() && w.layers.len == 0
	w.traverse(-1, false)
	w.show_sheet(w.current()!, sheets, opts)!
	pick := w.show_sheet(w.current()!, sheets, opts)!
	if _ := w.pick_sheet(pick, 'https://example.invalid') {
		assert false
	}
	w.pick_sheet(pick, picked)!
	assert !pick.active() && w.layers.len == 0
	assert w.entries().map(it.location.path) == [at, picked]
	w.traverse(-1, false)
	s := w.show_sheet(w.current()!, sheets, opts)!
	mut reload := recorded_window(w.entries().map(it.location), 1)!
	w.end()
	assert !s.active() && reload.layers.len == 0 && reload.current()!.location.path == at
	println('PASS one shared sheet entry, stale and outer action refusal, Back, Forward, replace on pick and reload')
}

fn test_tab_history_and_eligibility() ! {
	mut m := &PaintWorld{}
	r, h := m.open()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	wide := 'roam-test-app.wide'
	for workspace, view in {
		'secret': wide
		'c':      'roam-test-app.solo'
		'a':      'other.missing'
	} {
		no := h.tab(roomregistry.PageTarget{'workspace', workspace, ''}, view, [])!
		assert no.display.kind == 'unavailable' && no.target.kind == ''
	}
	for id in ['later', 'a', 'c'] {
		assert h.tab(roomregistry.PageTarget{'workspace', id, ''}, wide, [])!.display.kind == 'view'
	}
	kids := 'roam-test-app.kids'
	assert h.tab(roomregistry.PageTarget{'workspace', 'c', ''}, kids, [])!.display.id == kids
	assert h.tab(roomregistry.PageTarget{'workspace', 'later', ''}, kids, [])!.display.kind == 'unavailable'
	base := '/w/pi/a?view=roam-test-app.tabs'
	mut w := paint_window(base)!
	for id in ['c', 'other'] {
		f := w.resolve_page(h, '', false)!
		next := h.step(f, [id + '~' + wide], true)!
		w.apply_move(w.current()!, PageMove{ kind: 'push', path: next })!
	}
	rest := w.entries()[1]
	w.apply_move(w.current()!, PageMove{ kind: 'close', path: rest.location.path })!
	assert w.current()! == rest && w.entries().len == 3
	w.traverse(-1, false)
	assert w.current()!.location.path == base
	for pane in ['p2', 'p1'] {
		f := w.resolve_page(h, '', false)!
		next := h.step(f, ['c~roam-test-app.items', pane], true)!
		w.apply_move(w.current()!, PageMove{ kind: 'push', path: next })!
		assert w.resolve_page(h, '', false)!.display.piece == ['c~roam-test-app.items', pane]
	}
	mut restored := recorded_window(w.entries().map(it.location), 2)!
	assert restored.resolve_page(h, '', false)!.display.piece == [
		'c~roam-test-app.items',
		'p1',
	]
	println('PASS nested view eligibility, late kinds, tab close onto prior entry, pane route and restoration')
}
