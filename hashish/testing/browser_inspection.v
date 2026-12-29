module testing

import hashish.internal.contracts
import hashish.internal.model
import json2
import time

// Predicates run in the V test process on detached snapshots. No code,
// expressions, browser credentials or DOM references cross the boundary.
pub struct BrowserElement {
pub:
	found    bool
	visible  bool
	focused  bool
	disabled bool
	text     string
	value    string
}

pub struct AccessibleNode {
pub:
	role    string
	name    string
	value   string
	focused bool
}

fn browser_bool(row map[string]json2.Any, key string) !bool {
	value := model.field(row, key)
	if value !is bool { return error(page_unavailable) }
	return value
}

fn browser_string(row map[string]json2.Any, key string) !string {
	value := model.field(row, key)
	if value !is string { return error(page_unavailable) }
	if value.contains_u8(0) { return error(page_unavailable) }
	return value
}

fn browser_element(text string) !BrowserElement {
	row := browser_object(text, 6, false)!
	element := BrowserElement{
		found:    browser_bool(row, 'found')!
		visible:  browser_bool(row, 'visible')!
		focused:  browser_bool(row, 'focused')!
		disabled: browser_bool(row, 'disabled')!
		text:     browser_string(row, 'text')!
		value:    browser_string(row, 'value')!
	}
	if !contracts.browser_element(element.found, element.visible, element.focused, element.disabled,
		element.text.len + element.value.len) {
		return error(page_unavailable)
	}
	return element
}

pub fn (b Browser) element(selector string) !BrowserElement {
	return browser_element(b.call('element', selector, '')!)!
}

pub fn (b Browser) wait_for(selector string, predicate fn (BrowserElement) bool, site WaitSite) !BrowserElement {
	where := if site.at != '' || site.callers.len > 0 { site.label() } else {
		fn () string { return 'Browser element' }
	}
	t := b.begin_named('element', browser_input('element', selector, ''), 1, where)!
	defer { t.end(false, true) }
	timer := time.new_stopwatch()
	for i in 0 .. 500 {
		view := browser_element(t.send('element', selector, '')!)!
		ready := predicate(view)
		mut p := b.state
		p.lock.lock()
		active := contracts.browser_return(p.cases.active() && !t.wait.aborted(), p.closed, true, true, 0, 0)
		p.lock.unlock()
		if !active { return error(page_unavailable) }
		match contracts.browser_probe(ready, timer.elapsed().milliseconds(), i) {
			1 { return view }
			2 { time.sleep(16 * time.millisecond) }
			else { return error(page_unavailable) }
		}
	}
	return error(page_unavailable)
}

// The adapter omits ignored nodes and private fields. Do not silently
// truncate a tree: a test could mistake an incomplete result for absence.
pub fn (b Browser) accessibility() ![]AccessibleNode {
	text := b.call('accessibility', '', '')!
	value := model.parse_json(text) or { return error(page_unavailable) }
	if value !is []json2.Any || !contracts.browser_accessible(value.as_array().len,
		model.json_member_count(text, false), text.len) {
		return error(page_unavailable)
	}
	mut result := []AccessibleNode{}
	for item in value.as_array() {
		if item !is map[string]json2.Any || item.as_map().len != 4 {
			return error(page_unavailable)
		}
		row := item.as_map()
		result << AccessibleNode{browser_string(row, 'role')!, browser_string(row, 'name')!, browser_string(row, 'value')!, browser_bool(row, 'focused')!}
	}
	return result
}
