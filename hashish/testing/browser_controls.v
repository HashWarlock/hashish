module testing

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import json2
import time

// URLs never cross the adapter boundary. Keep only approved relative
// paths and the browser's empty document. Order and duplicates matter.
pub struct BrowserHistory {
pub:
	index int
	paths []string
}

pub struct BrowserBox {
pub:
	x      f64
	y      f64
	width  f64
	height f64
}

fn browser_object(text string, count int, integers bool) !map[string]json2.Any {
	value := model.parse_json(text) or { return error(page_unavailable) }
	if value !is map[string]json2.Any || value.as_map().len != count
		|| model.json_member_count(text, integers) != count {
		return error(page_unavailable)
	}
	return value.as_map()
}

fn browser_number(row map[string]json2.Any, key string) !f64 {
	value := model.field(row, key)
	match value {
		i8, i16, i32, int, i64, u8, u16, u32, u64, f32, f64 {
			n := value.f64()
			if n >= -1048576 && n <= 1048576 { return n }
		}
		else {}
	}
	return error(page_unavailable)
}

fn browser_box(text string) !BrowserBox {
	row := browser_object(text, 4, false)!
	rect := BrowserBox{browser_number(row, 'x')!, browser_number(row, 'y')!, browser_number(row, 'width')!, browser_number(row, 'height')!}
	if rect.width < 0 || rect.height < 0 { return error(page_unavailable) }
	return rect
}

pub fn (b Browser) box(selector string) !BrowserBox {
	return browser_box(b.call('box', selector, '')!)!
}

pub fn (b Browser) history() !BrowserHistory {
	return browser_history_result(b.call('history', '', '')!)!
}

fn browser_history_result(text string) !BrowserHistory {
	row := browser_object(text, 2, true)!
	index := int(browser_number(row, 'index')!)
	items := model.field(row, 'paths')
	if items !is []json2.Any { return error(page_unavailable) }
	mut paths := []string{}
	for item in items.as_array() {
		if item !is string { return error(page_unavailable) }
		paths << item
	}
	local := paths.all(it == 'about:blank' || safe_path(it))
	if !contracts.browser_history(index, paths.len, local) { return error(page_unavailable) }
	return BrowserHistory{index, paths}
}

pub fn (b Browser) viewport() Viewport {
	mut p := b.state
	p.lock.lock()
	defer { p.lock.unlock() }
	return p.viewport
}

// Size and scheme change independently. No command may interleave with
// reconfiguration. A lost reply leaves the device state uncertain.
pub fn (b Browser) size(width int, height int, phone bool) ! {
	t := b.begin('size', contracts.browser_start(true, width, height, true), 1)!
	mut done := false
	defer { t.end(true, done) }
	t.exchange('size', '', '', Viewport{width, height, phone, t.view.dark})!
	done = true
}

pub fn (b Browser) color_scheme(scheme string) ! {
	t := b.begin('color_scheme', scheme in ['light', 'dark'], 1)!
	mut done := false
	defer { t.end(true, done) }
	t.exchange('color_scheme', '', '', Viewport{ ...t.view, dark: scheme == 'dark' })!
	done = true
}

pub fn (b Browser) console_lines() []string {
	mut p := b.state
	p.lock.lock()
	defer { p.lock.unlock() }
	return p.console.clone()
}

pub fn (b Browser) allow_warnings(reason string) ! {
	mut p := b.state
	p.lock.lock()
	defer { p.lock.unlock() }
	if !contracts.browser_send(p.cases.active(), p.closed, p.busy, true, reason.len <= 512
		&& utf8.validate_str(reason) && reason.trim_space() != '', p.number) {
		return error(page_unavailable)
	}
	p.allow_warnings = true
}

// Pagehide may flush new warnings. Return only those from this transition.
pub fn (b Browser) leave() ![]string {
	t := b.begin('leave', true, 1)!
	mut done := false
	defer { t.end(true, done) }
	answer := t.exchange('leave', '', '', t.view)!
	done = true
	return answer.warnings
}

fn settled_sample(text string) !bool {
	row := browser_object(text, 4, true)!
	found := model.field(row, 'found')
	opaque := model.field(row, 'opaque')
	hit := model.field(row, 'hit')
	animations := int(browser_number(row, 'animations')!)
	if found !is bool || opaque !is bool || hit !is bool || animations < 0 {
		return error(page_unavailable)
	}
	return contracts.browser_settled(found.bool(), animations, opaque.bool(), hit.bool())
}

// Every probe samples animations, opacity and the centre hit together.
pub fn (b Browser) settled(selector string) ! {
	t := b.begin('settled', browser_input('settled', selector, ''), 1)!
	defer { t.end(false, true) }
	t.stable(selector)!
}

fn (t BrowserTurn) stable(selector string) ! {
	timer := time.new_stopwatch()
	for i in 0 .. 500 {
		ready := settled_sample(t.send('settled', selector, '')!)!
		match contracts.browser_probe(ready, timer.elapsed().milliseconds(), i) {
			1 { return }
			2 { time.sleep(16 * time.millisecond) }
			else { return error(page_unavailable) }
		}
	}
	return error(page_unavailable)
}
