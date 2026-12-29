module testing

import hashish.internal.contracts
import json2

pub struct BrowserPoint {
pub:
	x f64
	y f64
}

fn (t BrowserTurn) capacity(cost int) bool {
	mut p := t.page.state
	p.lock.lock()
	defer { p.lock.unlock() }
	return contracts.browser_reserve(p.number, cost)
}

fn (at BrowserPoint) inside(view Viewport) bool {
	return at.x >= 0 && at.x < view.width && at.y >= 0 && at.y < view.height
}

// Only inspection is available while a drag holds the mouse down.
// Copies of this handle expire before the release command is sent.
@[noinit]
pub struct HeldDrag {
	state &DragState
}

@[heap]
struct DragState {
	turn BrowserTurn
	permit chan bool = chan bool{cap: 1}
mut:
	count  int
	failed bool
}

fn (d HeldDrag) observe(action string, selector string) !string {
	mut s := d.state
	// A driver may call back into this handle. Refuse concurrent or
	// expired inspections without blocking or relying on try_lock,
	// which returns false in V's default Windows builds.
	select {
		_ := <-s.permit {}
		else { return error(page_unavailable) }
	}
	defer { s.permit <- true }
	mut p := s.turn.page.state
	p.lock.lock()
	n := p.number
	p.lock.unlock()
	if !contracts.browser_observe(s.failed, s.count, n)
		|| !browser_input(action, selector, '') {
		return error(page_unavailable)
	}
	s.count++
	return s.turn.send(action, selector, '') or {
		s.failed = true
		return error(page_unavailable)
	}
}

pub fn (d HeldDrag) screenshot() ! {
	d.observe('screenshot', '')!
}

pub fn (d HeldDrag) text(selector string) !string {
	return d.observe('text', selector)!
}

fn (t BrowserTurn) hold(callback fn (HeldDrag) !) ! {
	mut s := &DragState{ turn: t }
	s.permit <- true
	mut ok := true
	callback(HeldDrag{s}) or { ok = false }
	// Drain the only permit. This waits for an observation in progress
	// and permanently retires every copy before sending mouse_up.
	_ := <-s.permit
	if !ok || s.failed { return error(page_unavailable) }
}

@[params]
pub struct DragOptions {
pub:
	held ?fn (HeldDrag) !
}

pub fn (b Browser) drag(selector string, x f64, y f64, options DragOptions) ! {
	end := BrowserPoint{x, y}
	inspect := options.held != none
	cost := if inspect { 22 } else { 14 }
	t := b.begin('drag', browser_input('box', selector, ''), cost)!
	mut changed := false
	mut done := false
	defer { t.end(changed, done) }
	if !end.inside(t.view) { return error(page_unavailable) }
	box := browser_box(t.send('box', selector, '')!)!
	source := BrowserPoint{box.x + box.width / 2, box.y + box.height / 2}
	valid := source.inside(t.view) && box.width > 0 && box.height > 0
	if !contracts.browser_motion(false, t.view.phone, valid, inspect, t.capacity(cost - 1)) {
		return error(page_unavailable)
	}
	changed = true
	t.motion(false, source, end, options)!
	done = true
}

pub fn (b Browser) swipe(x1 f64, y1 f64, x2 f64, y2 f64) ! {
	source := BrowserPoint{x1, y1}
	end := BrowserPoint{x2, y2}
	t := b.begin('swipe', true, 12)!
	mut changed := false
	mut done := false
	defer { t.end(changed, done) }
	if !contracts.browser_motion(true, t.view.phone, source.inside(t.view) && end.inside(t.view),
		false, t.capacity(12)) {
		return error(page_unavailable)
	}
	changed = true
	t.motion(true, source, end, DragOptions{})!
	done = true
}

// V owns interpolation and ordering. The adapter only translates a single
// approved point into an input event. Never continue after a lost reply.
fn (t BrowserTurn) motion(touch bool, source BrowserPoint, end BrowserPoint, options DragOptions) ! {
	first := if touch { 0 } else { -1 }
	for i in first .. 12 {
		phase := contracts.browser_phase(touch, i)
		if phase == 4 {
			if callback := options.held { t.hold(callback)! }
		}
		action := match phase {
			1 { 'mouse_hover' }
			2 {
				if touch { 'touch_start' } else { 'mouse_down' }
			}
			3 {
				if touch { 'touch_move' } else { 'mouse_move' }
			}
			4 {
				if touch { 'touch_end' } else { 'mouse_up' }
			}
			else { return error(page_unavailable) }
		}
		at := if i <= 0 {
			source
		} else if i >= 10 {
			end
		} else {
			BrowserPoint{source.x + (end.x - source.x) * i / 10, source.y + (end.y - source.y) * i / 10}
		}
		t.send(action, '', if action == 'touch_end' { '' } else { json2.encode(at) })!
	}
}
