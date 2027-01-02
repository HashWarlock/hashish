module testing

import encoding.utf8
import hashish.internal.contracts
import json2

@[params]
pub struct BrowserModifiers {
pub:
	alt   bool
	ctrl  bool
	meta  bool
	shift bool
}

struct BrowserKeystroke {
	key       string
	code      string
	virtual   int
	modifiers int
	commands  []string
}

fn browser_keystroke(key string, mods BrowserModifiers) !BrowserKeystroke {
	mut code := key
	mut number := match key {
		'Backspace' { 8 }
		'Tab' { 9 }
		'Enter' { 13 }
		'Escape' { 27 }
		'PageUp' { 33 }
		'PageDown' { 34 }
		'End' { 35 }
		'Home' { 36 }
		'ArrowLeft' { 37 }
		'ArrowUp' { 38 }
		'ArrowRight' { 39 }
		'ArrowDown' { 40 }
		'Delete' { 46 }
		'=' { 187 }
		else { 0 }
	}
	if number == 0 && key.len == 1 && key[0].is_alnum() {
		code = if key[0].is_digit() { 'Digit' + key } else { 'Key' + key.to_upper() }
		number = int(key.to_upper()[0])
	}
	if key == '=' { code = 'Equal' }
	modifiers := contracts.browser_modifiers(mods.alt, mods.ctrl, mods.meta, mods.shift)
	commands := if key == 'Backspace' { ['deleteBackward'] } else { []string{} }
	if !contracts.browser_key_allowed(number, modifiers, commands.len == 1) {
		return error(page_unavailable)
	}
	return BrowserKeystroke{key, code, number, modifiers, commands}
}

// Emit a matched pair on one page. As with a failed pointer release, a
// lost key acknowledgement retires the entire context.
pub fn (b Browser) press(key string, mods BrowserModifiers) ! {
	frame := json2.encode(browser_keystroke(key, mods)!)
	t := b.begin('press', true, 2)!
	mut done := false
	defer { t.end(true, done) }
	t.send('key_down', '', frame)!
	t.send('key_up', '', frame)!
	done = true
}

// Insert into the already focused element without clicking it again.
pub fn (b Browser) insert_text(value string) ! {
	valid := value.len <= 4096 && utf8.validate_str(value) && !value.contains_u8(0)
	t := b.begin('insert_text', valid, 1)!
	defer { t.end(false, true) }
	t.send('insert_text', '', value)!
}

fn (t BrowserTurn) center_point(selector string) !BrowserPoint {
	box := browser_box(t.send('box', selector, '')!)!
	at := BrowserPoint{box.x + box.width / 2, box.y + box.height / 2}
	if !at.inside(t.view) || box.width <= 0 || box.height <= 0 { return error(page_unavailable) }
	return at
}

pub fn (b Browser) hover(selector string) ! {
	t := b.begin('hover', browser_input('box', selector, ''), 2)!
	defer { t.end(false, true) }
	t.send('mouse_hover', '', json2.encode(t.center_point(selector)!))!
}

// Keep focus where a touch puts it. The test can inspect the resulting
// state rather than simulating a click with a mouse.
pub fn (b Browser) tap(selector string) ! {
	t := b.begin('tap', browser_input('box', selector, ''), 4)!
	mut changed := false
	mut done := false
	defer { t.end(changed, done) }
	if !t.view.phone { return error(page_unavailable) }
	t.stable(selector)!
	at := t.center_point(selector)!
	if !contracts.browser_motion(true, t.view.phone, at.inside(t.view), false, t.capacity(2)) {
		return error(page_unavailable)
	}
	changed = true
	t.send('touch_start', '', json2.encode(at))!
	t.send('touch_end', '', '')!
	done = true
}

// A row can change while pressed. Always release at the original point.
pub fn (b Browser) press_mouse(selector string, options DragOptions) ! {
	cost := if options.held != none { 11 } else { 3 }
	t := b.begin('press_mouse', browser_input('box', selector, ''), cost)!
	mut changed := false
	mut done := false
	defer { t.end(changed, done) }
	at := json2.encode(t.center_point(selector)!)
	changed = true
	t.send('mouse_down', '', at)!
	if callback := options.held { t.hold(callback)! }
	t.send('mouse_up', '', at)!
	done = true
}

struct BrowserWheel {
	x  int
	y  int
	dx int
	dy int
}

// The point belongs to the current emulated viewport, in CSS pixels.
// A lost acknowledgement cannot be retried on the same page.
pub fn (b Browser) wheel(x int, y int, dx int, dy int) ! {
	t := b.begin('wheel', true, 1)!
	mut sent := false
	mut done := false
	defer { t.end(sent, done) }
	if !contracts.browser_wheel(t.view.width, t.view.height, x, y, dx, dy) {
		return error(page_unavailable)
	}
	sent = true
	t.send('mouse_wheel', '', json2.encode(BrowserWheel{x, y, dx, dy}))!
	done = true
}
