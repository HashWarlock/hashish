module roomregistry

import json2
import os
import time

const paint_app = 'roam-piece-probe.app'
const gear_app = 'roam-gear-probe.app'

struct PaintRecord {
	piece       []string
	current     bool
	redraw      bool
	kept        bool
	drawing     string
	replacement string
	value       string
	inner       []string
	focused     bool
	root        string
}

struct PaintTrace {
	id     string
	home   bool
	frames []PaintRecord
}

struct PaintData {
	revision string
	traces   []PaintTrace
}

@[heap]
struct PaintFixture {
mut:
	app           string = paint_app
	slot          PageLocation
	count         int
	props         PageProps
	version       i64  = 1
	allowed       bool = true
	revision      i64  = 1
	on_paint      ?fn () !
	on_parse      ?fn () !
	invalid_start bool
}

fn (l &PaintFixture) host() !(Registry, PageHost) {
	r := open('sha256:' + 'a'.repeat(64), 'orders', '00000000-0000-0000-0000-000000000006',
		.page_apps, fn [l] (q Check) Grant {
			return Grant{true, true, q.action != 'invoke' || l.allowed, 1, time.now().unix_milli() + 60000}
		})!
	r.register(Owner{'roam-piece-probe', ''}, [Item{ key: paint_app, reference: 'piece' }])!
	r.register(Owner{'roam-gear-probe', ''}, [Item{
		key:       gear_app
		reference: 'gear'
		app:       AppOptions{ settings: true, piece: ['~settings'] }
	}])!
	return r, r.page_host(fn [l] (t PageTarget) PageRead {
		if t.workspace == 'pending' { return PageRead{ state: 'loading' } }
		if t.kind == 'person' {
			return PageRead{ state: 'ready', version: l.version, rows: [PageRow{ workspace: 'pi' }] }
		}
		mut rows := [PageRow{'pi', l.app}]
		if t.workspace != 'pi' { rows << PageRow{ workspace: t.workspace } }
		return PageRead{
			state:   'ready'
			version: l.version
			rows:    rows
			views:   PageViews{ own: [PageView{ id: 'tests.read', nests: true }] }
		}
	})!
}

fn (mut l PaintFixture) painter() PagePainter {
	return PagePainter{
		revision: l.revision
		location: fn [l] () !PageLocation { return l.slot }
		parse:    fn [mut l] (f PageFrame, p []string) !PagePiece {
			if act := l.on_parse {
				l.on_parse = none
				act()!
			}
			if p.len == 0 {
				if l.invalid_start { return PagePiece{ valid: true, canonical: ['bad'] } }
				return PagePiece{
					valid: true
					value: if f.display.id == gear_app {
						'main'
					} else {
						''
					}
				}
			}
			if f.display.id == gear_app && p[0] == '~settings' {
				return PagePiece{ valid: true, value: 'settings', inner: p[1..].clone() }
			}
			if f.display.id == paint_app && p == ['ok'] {
				return PagePiece{ valid: true, value: 'ok' }
			}
			return PagePiece{}
		}
		render:   fn [mut l] (props PageProps, entry Entry) !json2.Any {
			if act := l.on_paint {
				l.on_paint = none
				act()!
			}
			assert props.drawing == entry.item.key
			l.count++
			l.props = props
			return json2.Any(props.value)
		}
	}
}

fn paint_fixture_trace(trace PaintTrace) ! {
	mut l := &PaintFixture{ app: trace.id }
	r, h := l.host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	mut mount := i64(0)
	for i, row in trace.frames {
		path := if trace.home { '' } else { '/w/pi' }
		piece := if row.piece.len == 0 {
			if trace.home { '/' } else { '' }
		} else {
			'/-/' + row.piece.join('/')
		}
		at := path + piece + '?app=' + trace.id
		l.slot = PageLocation{1, at, row.current}
		frame := h.page(at, '', false)!
		assert frame.display.kind == 'app'
		calls := l.count
		out := h.paint(frame, l.painter())!
		assert (out.mount == mount) == row.kept, i.str()
		assert out.redraw == row.redraw && (calls != l.count) == row.redraw
		assert out.replacement == row.replacement
		assert out.location == l.slot && out.mount > 0
		assert l.props.drawing == row.drawing && l.props.root == row.root
		assert l.props.value == row.value && l.props.inner == row.inner
		assert (l.props.focus.kind != '') == row.focused
		if out.redraw {
			assert out.output == json2.Any(row.value)
		} else {
			assert out.output == json2.Any(json2.null)
		}
		mount = out.mount
	}
}

fn test_pi_page_component_mounts() ! {
	s := $embed_file('@VMODROOT/hashish/internal/roomregistry/testdata/pi-page-paint.json').to_string()
	pi := json2.decode[PaintData](s)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && pi.traces.len == 8
	mut commits := 0
	mut paints := 0
	mut corrections := 0
	for trace in pi.traces {
		paint_fixture_trace(trace)!
		commits += trace.frames.len
		paints += trace.frames.filter(it.redraw).len
		corrections += trace.frames.filter(it.replacement != '').len
	}
	assert commits == 27 && paints == 18 && corrections == 6
	println('PASS 8 Pi PageView traces, 27 commits, 18 component renders and 6 corrections')
}

fn test_page_component_recheck() ! {
	for which in ['navigate', 'history', 'supersede', 'grant', 'component', 'codec', 'failure',
		'bad-start'] {
		mut l := &PaintFixture{}
		r, h := l.host()!
		defer {
			h.close() or {}
			r.close() or {}
		}
		at := '/w/pi/-/bad?app=' + paint_app
		l.slot = PageLocation{4, at, true}
		f := h.page(at, '', false)!
		l.on_paint = fn [mut l, which, at] () ! {
			match which {
				'navigate' { l.slot = PageLocation{4, '/w/pi', true} }
				'history' { l.slot = PageLocation{5, at, true} }
				'supersede' { l.slot = PageLocation{4, at, false} }
				'grant' { l.allowed = false }
				'component' { l.version++ }
				'failure' { return error('discard') }
				else {}
			}
		}
		if which == 'codec' { l.on_parse = fn [mut l] () ! { l.allowed = false } }
		if which == 'bad-start' { l.invalid_start = true }
		if _ := h.paint(f, l.painter()) {
			assert false, which
		}
		if which in ['codec', 'bad-start'] {
			assert l.count == 0
		}
		l.allowed = true
		l.slot = PageLocation{4, at, true}
		l.invalid_start = false
		if _ := h.paint(f, l.painter()) {
			assert false, 'a denied frame revived'
		}
	}
	println('PASS late history, same-address Back, access loss, reader revocation, invalid start and failed draw')
}

fn test_page_component_modal_and_focus() ! {
	mut l := &PaintFixture{ app: gear_app }
	r, h := l.host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	base := '/w/pi/-/bad?app=' + gear_app
	modal := base + '&modal=lab.search/plan'
	f := h.page(modal, '', false)!
	l.slot = PageLocation{1, modal, true}
	l.on_paint = fn [mut l, base] () ! { l.slot = PageLocation{1, base, true} }
	first := h.paint(f, l.painter())!
	assert first.replacement == '/w/pi?app=' + gear_app
	assert h.paint(f, l.painter())!.replacement == ''
	l.slot = PageLocation{2, modal, true}
	second := h.paint(f, l.painter())!
	assert !second.redraw && second.mount == first.mount
	assert second.replacement == '/w/pi?app=' + gear_app + '&modal=lab.search/plan'
	l.slot = PageLocation{3, '/w/pi/pending', true}
	held := h.page(l.slot.address, '', false)!
	assert held.held != '' && h.paint(held, l.painter())!.replacement == ''
	l.slot = PageLocation{4, '/w/pi/lab?app=' + gear_app, true}
	next := h.page(l.slot.address, '', false)!
	focus := h.paint(next, l.painter())!
	assert focus.redraw && focus.mount == first.mount && l.props.focus.workspace == 'lab'
	assert l.props.root == 'pi' && l.props.path == ['pi', 'lab']
	links := h.links(next)!
	gear := links.move(PageTarget{'workspace', 'pi', ''}, PageDestination{ kind: 'settings' }, PageOptions{})!
	assert gear.path == '/w/pi/-/~settings?app=' + gear_app
	l.revision++
	updated := h.paint(next, l.painter())!
	assert updated.mount != focus.mount
	assert h.page('/w/pi/p/sam', '', false)!.display.kind == 'none'
	back := h.page(l.slot.address, '', false)!
	after := h.paint(back, l.painter())!
	assert after.redraw && after.mount != updated.mount
	mut prev := i64(0)
	for id in ['one', 'two'] {
		at := '/w/pi/t/' + id + '/settings'
		l.slot = PageLocation{6, at, true}
		out := h.paint(h.page(at, '', false)!, l.painter())!
		assert l.props.kind == 'settings' && l.props.target.id == id && out.mount != prev
		prev = out.mount
	}
	println('PASS modal preservation, no reopened overlay, held page, app focus, Settings, no-view retirement and target remounts')
}

fn test_page_paint_timing() ! {
	if os.getenv('HASHISH_PAINT_BENCH') != '1' { return }
	mut l := &PaintFixture{}
	r, h := l.host()!
	defer {
		h.close() or {}
		r.close() or {}
	}
	start := '/w/pi?app=' + paint_app
	second := '/w/pi/-/ok?app=' + paint_app
	painter := l.painter()
	for i in 0 .. 210 {
		address := if i % 2 == 0 { start } else { second }
		l.slot = PageLocation{i + 1, address, true}
		frame := h.page(address, '', false)!
		a := time.new_stopwatch()
		out := h.paint(frame, painter)!
		render_ns := a.elapsed().nanoseconds()
		b := time.new_stopwatch()
		again := h.paint(frame, painter)!
		reuse_ns := b.elapsed().nanoseconds()
		assert out.redraw && !again.redraw && out.mount == again.mount
		if i >= 10 { println('TIMING ' + render_ns.str() + ' ' + reuse_ns.str()) }
	}
}
