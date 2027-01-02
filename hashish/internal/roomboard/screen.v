module roomboard

// One trusted hold per mounted view. The host authenticates and serializes
// access. The browser supplies neither the board address nor any grant.
// Pi canvas/board-view.tsx, camera.ts and toolbar.tsx.
import hashish.internal.contracts
import hashish.internal.dashboard
import hashish.internal.model { digest, field, sha, str_field }
import json2
import math
import rand

const screen_tools = ['pen', 'text', 'eraser']

pub struct ScreenSize {
pub:
	width  int
	height int
	stored ?dashboard.BoardCamera
}

struct Writing {
mut:
	id     string
	x      f64
	y      f64
	size   f64 = 24
	color  string
	text   string
	shared ?TextView
}

struct ViewState {
mut:
	serial   i64 = 1
	closed   bool
	busy     bool
	width    int
	height   int
	camera   dashboard.BoardCamera = dashboard.BoardCamera{ zoom: 1 }
	decided  bool
	stored   bool
	tool     int    = 1
	color    string = 'ink'
	stroke   string = 'medium'
	follow   string
	editor   ?Writing
	confirm  string
	reviewed i64 = -1
}

@[noinit]
pub struct Screen {
	hold  Hold
	tab   string
	epoch i64
	state &ViewState
}

fn valid_extent(w int, h int) bool {
	return w > 0 && h > 0 && w <= 16384 && h <= 16384
}

// A stored camera is a convenience, never evidence of access.
pub fn screen(hold Hold, size ScreenSize) !Screen {
	if !valid_extent(size.width, size.height) || hold.b.scope.kind != 'person' {
		return error(invalid)
	}
	a := hold.access()!
	mut state := &ViewState{ width: size.width, height: size.height }
	if saved := size.stored {
		saved.point(0, 0)!
		state.camera = saved
		state.stored = true
	}
	s := Screen{hold, rand.uuid_v4(), a.generation, state}
	s.grant(1)!
	return s
}

fn (s Screen) grant(op int) !Grant {
	if s.state.closed { return error(unavailable) }
	a := s.hold.access()!
	g := a.grant(s.hold.b.scope, s.hold.workspace)
	if !contracts.board_page_gate(op, s.hold.live(), g.read, g.draw, g.wipe, s.epoch, g.generation) {
		return error(unavailable)
	}
	return g
}

pub fn (s Screen) close() {
	mut p := s.state
	if p.closed { return }
	s.cancel_draft()
	p.closed = true
	p.dismiss()
	s.hold.leave(s.tab) or {}
}

// Let a trusted page-slot adapter store this by product, board and person.
pub fn (s Screen) camera() !dashboard.BoardCamera {
	s.grant(1)!
	return s.state.camera
}

fn (mut p ViewState) dismiss() {
	if label := p.editor {
		if editor := label.shared { editor.close() }
	}
	p.editor = none
	p.confirm = ''
	p.reviewed = -1
}

fn (s Screen) enter() ! {
	mut p := s.state
	if p.closed || p.busy { return error(unavailable) }
	p.busy = true
}

fn (s Screen) leave() {
	mut p := s.state
	p.busy = false
}

fn (s Screen) peer(view map[string]json2.Any) (string, bool) {
	who := field(view, 'by')
	own := str_field(who.as_map(), 'person') == s.hold.b.scope.principal
	return sha(s.tab + '/' + digest(who))[7..], own
}

fn (s Screen) follow(views []json2.Any, own_gesture bool) {
	mut p := s.state
	if p.follow == '' { return }
	for value in views {
		m := value.as_map()
		key, own := s.peer(m)
		if !contracts.board_page_follow(p.follow == key, true, own_gesture, own) { continue }
		r := field(m, 'viewport').as_map()
		w, h := field(r, 'w').f64(), field(r, 'h').f64()
		z := math.clamp(math.min(f64(p.width) / math.max(1.0, w), f64(p.height) / math.max(1.0, h)), 0.1, 8.0)
		p.camera = dashboard.BoardCamera{field(r, 'x').f64() + (w - f64(p.width) / z) / 2, field(r, 'y').f64() + (h - f64(p.height) / z) / 2, z}
		return
	}
	p.follow = ''
}

fn (mut p ViewState) fit(items []json2.Any) ! {
	if items.len == 0 {
		p.camera = dashboard.BoardCamera{ zoom: 1 }
		return
	}
	mut bounds := []dashboard.BoardRect{cap: items.len}
	for item in items { bounds << box(item.as_map())! }
	p.camera = dashboard.board_fit(dashboard.board_bounds(bounds)!, p.width, p.height)!
}

fn (s Screen) present(rows Page, draw bool) ![]json2.Any {
	mut p := s.state
	if contracts.board_page_fit(p.stored, p.decided, p.width, p.height, rows.items.len) {
		p.fit(rows.items)!
	}
	p.decided = true
	if p.follow != '' { s.follow(s.hold.here()!.viewers, false) }
	if label := p.editor {
		if !draw {
			p.dismiss()
			return error(unavailable)
		}
		if shared := label.shared {
			head := shared.head(shared.state.next) or {
				p.dismiss()
				return error(conflict)
			}
			if !contracts.board_page_editor(draw, head.z == shared.z, head.lineage == shared.lineage, !shared.state.closed) {
				p.dismiss()
				return error(conflict)
			}
		}
	}
	c := p.camera
	viewport := dashboard.BoardRect{math.clamp(c.x, -1e6, 1e6), math.clamp(c.y, -1e6, 1e6), f64(p.width) / c.zoom, f64(p.height) / c.zoom, 0}
	s.hold.look(s.tab, {
		'viewport': rect_data(viewport)
		'cursor':   json2.Any(json2.null)
	})!
	return s.hold.here()!.viewers
}

fn screen_op(action string) int {
	return match action {
		'refresh' { 1 }
		'pan', 'zoom', 'wheel', 'fit', 'resize', 'follow', 'gesture' { 2 }
		'tool', 'color', 'stroke' { 3 }
		'type', 'finish' { 4 }
		'undo' { 5 }
		'redo' { 6 }
		'ask' { 7 }
		'clear' { 8 }
		'cancel' { 9 }
		else { 0 }
	}
}

// Reject fields that might otherwise be mistaken for trusted metadata.
fn event_fields(name string, d map[string]json2.Any) ! {
	for k, _ in d {
		if k == 'action' { continue }
		valid := match name {
			'pan' { k in ['x', 'y'] }
			'zoom' { k in ['x', 'y', 'factor'] }
			'wheel' { k in ['x', 'y', 'delta'] }
			'resize' { k in ['w', 'h'] }
			'gesture' { k in ['pan', 'cancelled', 'points', 'second', 'fingers'] }
			'follow', 'stroke', 'color', 'tool' { k == 'value' }
			'type', 'finish' { k == 'text' }
			'clear' { k == 'confirmation' }
			else { false }
		}
		if !valid { return error(invalid) }
	}
}

fn (s Screen) cancel_draft() {
	if label := s.state.editor {
		s.grant(4) or { return }
		s.hold.motion({
			'kind': json2.Any('cancel')
			'item': label.id
		}) or {}
	}
}

// The caller supplies a decoded event and the view and serial from the
// previous projection. Reacquire view() after a refusal. A stale request
// never replays a write, including after a lost reply.
pub fn (s Screen) dispatch(tab string, serial i64, input json2.Any) !json2.Any {
	s.enter()!
	defer { s.leave() }
	mut p := s.state
	next := contracts.board_page_ticket(p.serial, serial, s.tab == tab)
	if next < 0 || input !is map[string]json2.Any { return error(invalid) }
	d := input.as_map()
	name := str_field(d, 'action')
	op := screen_op(name)
	g := s.grant(op)!
	event_fields(name, d)!
	p.serial = next
	if p.confirm != '' && name !in ['cancel', 'clear', 'refresh', 'resize'] {
		return error(invalid)
	}
	rows := s.hold.items()!
	match op {
		1 {}
		2 { s.navigate(name, d, rows, g.draw)! }
		3 {
			if p.editor != none { return error(invalid) }
			value := field(d, 'value')
			if name == 'tool' {
				index := screen_tools.index(str_field(d, 'value'))
				if index < 0 { return error(invalid) }
				p.tool = index + 1
			} else {
				look(name, value)!
				if name == 'color' { p.color = value.str() } else { p.stroke = value.str() }
			}
		}
		4 { s.write_label(name, d, rows.revision)! }
		5, 6 {
			if p.editor != none { return error(invalid) }
			s.hold.b.step_at(op == 5, rows.revision, s.epoch)!
		}
		7 {
			if p.editor != none { return error(invalid) }
			p.confirm = rand.uuid_v4()
			p.reviewed = rows.revision
		}
		8 {
			valid := contracts.board_page_clear(g.wipe, p.confirm != '', p.confirm == str_field(d, 'confirmation'), p.reviewed, rows.revision)
			p.dismiss()
			if !valid { return error(conflict) }
			s.hold.b.edit_at('clear', [], rows.revision, s.epoch)!
		}
		9 {
			s.cancel_draft()
			p.dismiss()
		}
		else { return error(invalid) }
	}
	return s.project()!
}

pub fn (s Screen) view() !json2.Any {
	s.enter()!
	defer { s.leave() }
	return s.project()!
}

fn (s Screen) navigate(action string, d map[string]json2.Any, rows Page, draw bool) ! {
	mut p := s.state
	if action == 'follow' {
		key := str_field(d, 'value')
		if key == '' { return error(invalid) }
		p.follow = if p.follow == key { '' } else { key }
		s.follow(s.hold.here()!.viewers, false)
		return
	}
	if action == 'resize' {
		w, h := number(field(d, 'w'), 1, 16384)!, number(field(d, 'h'), 1, 16384)!
		if w != math.floor(w) || h != math.floor(h) { return error(invalid) }
		p.width = int(w)
		p.height = int(h)
		return
	}
	s.follow([], true)
	if action == 'fit' {
		p.fit(rows.items)!
		return
	}
	if action == 'gesture' {
		pan := field(d, 'pan')
		cancel := field(d, 'cancelled')
		if ('pan' in d && pan !is bool) || ('cancelled' in d && cancel !is bool) {
			return error(invalid)
		}
		fingers := number(d['fingers'] or { json2.Any(1) }, 1, 2)!
		if fingers != math.floor(fingers) || (fingers == 2) != ('second' in d) {
			return error(invalid)
		}
		mode := contracts.board_page_press(p.tool, draw, pan.bool(), int(fingers), cancel.bool())
		if mode == 0 { return }
		if mode in [2, 3, 4] { s.grant(4)! }
		s.gesture(mode, d, rows)!
		return
	}
	x, y := number(field(d, 'x'), -1e6, 1e6)!, number(field(d, 'y'), -1e6, 1e6)!
	if action == 'pan' {
		p.camera = p.camera.pan(x, y)!
		return
	}
	factor := if action == 'wheel' {
		math.exp(-0.01 * number(field(d, 'delta'), -2000, 2000)!)
	} else {
		number(field(d, 'factor'), 0.000001, 1000000)!
	}
	p.camera = p.camera.zoom_at(factor, x, y)!
}
