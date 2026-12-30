module testing

import hashish.internal.contracts
import json2
import math

struct ControlPosition {
	found      bool
	animations int
	opaque     bool
	hit        bool
	ready      bool
}

struct ControlInput {
	action string
	x      f64
	y      f64
}

struct ControlMotion {
	box   BrowserBox
	x     f64
	y     f64
	held  bool
	drag  []ControlInput
	swipe []ControlInput
}

struct ControlSize {
	width  int
	height int
	phone  bool
	dark   bool
	toggle bool
}

struct ControlExit {
	delta    []string
	warnings []string
	errors   []string
	lines    []string
}

struct ControlCases {
	revision string
	poses    []ControlPosition
	gestures []ControlMotion
	sizes    []ControlSize
	history  []BrowserHistory
	leaving  ControlExit
}

fn control_cases() !ControlCases {
	data := $embed_file('@VMODROOT/hashish/testing/testdata/pi-browser-controls.json').to_string()
	rows := json2.decode[ControlCases](data, strict: true)!
	assert rows.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return rows
}

struct Controls {
mut:
	seen         []BrowserRequest
	captured     []HeldDrag
	observations int
	answers      map[string]string
	events       []BrowserEvent
	fault        string
	during       fn (BrowserRequest) = fn (_ BrowserRequest) {}
}

fn (mut d Controls) answer(q BrowserRequest) !BrowserReply {
	d.seen << q
	d.during(q)
	events := d.events.clone()
	d.events.clear()
	if d.fault == q.action { return error('private driver detail') }
	if d.fault == 'stale-' + q.action {
		return BrowserReply{q.page, q.sequence - 1, true, '', events}
	}
	if d.fault == 'other-' + q.action { return BrowserReply{'other', q.sequence, true, '', events} }
	return BrowserReply{q.page, q.sequence, true, d.answers[q.action] or { '' }, events}
}

fn (mut d Controls) browser(c CaseWaits, errors PageErrors, v Viewport) !Browser {
	return start_browser(c, errors, v, fn [mut d] (q BrowserRequest) !BrowserReply {
		return d.answer(q)!
	})!
}

fn check_motion(sent []BrowserRequest, expected []ControlInput) ! {
	assert sent.len == expected.len
	for i, req in sent {
		assert req.action == expected[i].action
		if req.action in ['screenshot', 'touch_end'] {
			assert req.value == ''
		} else {
			point := json2.decode[BrowserPoint](req.value, strict: true)!
			assert math.abs(point.x - expected[i].x) < 0.000001
			assert math.abs(point.y - expected[i].y) < 0.000001
		}
	}
}

fn test_pinned_browser_gestures_and_held_lifetime() ! {
	c := new_case_waits('gesture streams')
	defer { c.end(false) }
	mut d := &Controls{}
	b := d.browser(c, new_page_errors(true, ''), Viewport{390, 844, true, true})!
	defer { b.close() or {} }
	rows := control_cases()!
	assert rows.gestures.len == 4
	for row in rows.gestures {
		d.answers['box'] = json2.encode(row.box)
		assert b.box('#tile')! == row.box
		from := d.seen.len
		if row.held {
			d.captured.clear()
			b.drag('#tile', row.x, row.y,
				held: fn [mut d, b] (handle HeldDrag) ! {
					d.captured << handle
					// Other calls cannot take the pointer during the callback.
					if _ := b.click('#other') {
						assert false
					}
					handle.screenshot()!
				}
			)!
			assert d.captured.len == 1
			if _ := d.captured.first().screenshot() {
				assert false
			}
		} else {
			b.drag('#tile', row.x, row.y)!
		}
		assert d.seen[from].action == 'box'
		check_motion(d.seen[from + 1..], row.drag)!
		at := d.seen.len
		b.swipe(row.box.x + row.box.width / 2, row.box.y + row.box.height / 2, row.x, row.y)!
		check_motion(d.seen[at..], row.swipe)!
	}
	for i, req in d.seen {
		assert req.sequence == i + 1 && req.page == d.seen[0].page
	}
}

fn test_pinned_browser_layout_history_and_exit_warnings() ! {
	rows := control_cases()!
	assert rows.sizes.len == 4 && rows.history.len == 4 && rows.poses.len == 16
	c := new_case_waits('controls')
	defer { c.end(false) }
	errors := new_page_errors(true, '')
	mut d := &Controls{}
	b := d.browser(c, errors, Viewport{})!
	defer { b.close() or {} }
	for size in rows.sizes {
		previous := b.viewport()
		b.size(size.width, size.height, size.phone)!
		assert previous.dark == b.viewport().dark
		assert (previous.phone != b.viewport().phone) == size.toggle
		b.color_scheme(if size.dark { 'dark' } else { 'light' })!
		assert b.viewport() == Viewport{size.width, size.height, size.phone, size.dark}
		assert d.seen.last().viewport == b.viewport()
	}
	for row in rows.history {
		d.answers['history'] = json2.encode(row)
		assert b.history()! == row
	}
	for row in rows.poses {
		sample := '{"found":${row.found},"opaque":${row.opaque},"hit":${row.hit},"animations":${row.animations}}'
		assert settled_sample(sample)! == row.ready
	}
	d.answers['settled'] = '{"found":true,"animations":1,"opaque":true,"hit":true}'
	d.during = fn [mut d] (q BrowserRequest) {
		if q.action != 'settled' { return }
		d.observations++
		if d.observations == 3 {
			d.answers['settled'] = '{"found":true,"animations":0,"opaque":true,"hit":true}'
		}
	}
	b.settled('#tile')!
	assert d.observations == 3
	d.during = fn (_ BrowserRequest) {}
	d.events = [BrowserEvent{'warning', '1 warning: before'}]
	b.ready('#tile')!
	b.allow_warnings('intentional read')!
	d.events = [BrowserEvent{'warning', '2 warning: late'}, BrowserEvent{'warning', 'unrelated'},
		BrowserEvent{'warning', '3 warning: final'}]
	assert b.leave()! == rows.leaving.delta
	assert b.console_lines() == rows.leaving.lines
	assert errors.warnings() == rows.leaving.warnings
	assert errors.errors() == rows.leaving.errors
	// Allowing one page must not relax another, even with a shared ledger.
	mut other := &Controls{}
	sibling := other.browser(c, errors, Viewport{})!
	other.events = [BrowserEvent{'warning', '4 warning: sibling'}]
	assert sibling.leave()! == ['4 warning: sibling']
	assert errors.errors().last() == '4 warning: sibling'
	sibling.close()!
}

fn test_controls_reject_malformed_snapshots_and_unsafe_targets() ! {
	c := new_case_waits('input bounds')
	defer { c.end(false) }
	mut d := &Controls{}
	b := d.browser(c, new_page_errors(false, ''), Viewport{})!
	defer { b.close() or {} }
	if _ := b.size(239, 500, true) {
		assert false
	}
	if _ := b.size(390, 4097, true) {
		assert false
	}
	if _ := b.color_scheme('system') {
		assert false
	}
	if _ := b.allow_warnings(' ') {
		assert false
	}
	if _ := b.swipe(1, 2, 3, 4) {
		assert false
	}
	if _ := b.drag('#tile', 1280, 100) {
		assert false
	}
	if _ := b.box('#bad,main') {
		assert false
	}
	if _ := b.settled('body') {
		assert false
	}
	assert d.seen.len == 1
	b.size(390, 844, true)!
	for x in [-1.0, 390.0, math.inf(1), math.nan()] {
		if _ := b.drag('#tile', x, 1) {
			assert false
		}
		if _ := b.swipe(x, 1, 2, 3) {
			assert false
		}
		if _ := b.swipe(1, 2, 3, x * 3) {
			assert false
		}
	}
	assert d.seen.len == 2
	for raw in ['{}', 'null', '{"x":1,"y":0,"height":2,"width":0,"width":4}',
		'{"x":0,"y":0,"width":-1,"height":1}', '{"x":0,"y":"1","width":3,"height":1}',
		'{"x":0,"y":0,"width":3,"extra":1}', '{"x":1048577,"y":0,"width":1,"height":1}'] {
		d.answers['box'] = raw
		if _ := b.box('#tile') {
			assert false
		}
	}
	for raw in ['{"index":0,"paths":[]}', '{"index":1,"paths":["/w"]}', '{"index":0.5,"paths":["/w"]}',
		'{"index":"0","paths":["/w"]}', '{"index":0,"paths":["/a","/../b"]}',
		'{"index":0,"paths":["/a?session=1"]}', '{"index":0,"paths":["//other"]}',
		'{"index":0,"paths":[2]}', '{"index":0,"paths":["https://example.org/"]}',
		'{"index":0,"paths":"a"}', '{"index":2,"index":0,"paths":["/w"]}',
		json2.encode(BrowserHistory{0, []string{len: 129, init: '/w'}})] {
		d.answers['history'] = raw
		if _ := b.history() {
			assert false
		}
	}
	for raw in ['{"found":1,"opaque":true,"animations":0,"hit":true}',
		'{"found":true,"opaque":true,"animations":-1,"hit":true}',
		'{"found":true,"opaque":"yes","animations":0,"hit":true}'] {
		d.answers['settled'] = raw
		if _ := b.settled('#tile') {
			assert false
		}
	}
	for rect in [BrowserBox{0, 0, 0, 8}, BrowserBox{390, 20, 5, 5}] {
		d.answers['box'] = json2.encode(rect)
		if _ := b.drag('#tile', 15, 15) {
			assert false
		}
		assert d.seen.last().action == 'box'
	}
	d.events = [BrowserEvent{'log', 'valid prefix'}, BrowserEvent{'bad', 'wrong'}]
	if _ := b.ready('#tile') {
		assert false
	}
	assert b.console_lines() == []
	for i in 0 .. 257 {
		d.events = [BrowserEvent{'log', 'line ${i}'}]
		b.ready('#tile')!
	}
	assert b.console_lines().len == 256
	assert b.console_lines().first() == 'line 1'
}

fn test_device_changes_commit_only_valid_replies_and_failed_gestures_retire_the_page() ! {
	for fault in ['size', 'other-size', 'stale-color_scheme', 'mouse_down', 'stale-mouse_move',
		'other-mouse_up', 'touch_start', 'touch_move', 'touch_end', 'screenshot', 'callback', 'cancel',
		'close'] {
		c := new_case_waits('failed interaction')
		mut d := &Controls{ fault: fault }
		d.answers['box'] = json2.encode(BrowserBox{10, 10, 5, 5})
		initial := Viewport{390, 844, true, true}
		b := d.browser(c, new_page_errors(true, ''), initial)!
		mut rejected := false
		if fault.contains('size') {
			b.size(1280, 900, false) or { rejected = true }
		} else if fault.contains('color_scheme') {
			b.color_scheme('light') or { rejected = true }
		} else if fault.starts_with('touch_') {
			b.swipe(3, 2, 10, 20) or { rejected = true }
		} else {
			d.fault = if fault == 'close' { '' } else { fault }
			b.drag('#tile', 10, 20,
				held: fn [b, c, fault] (handle HeldDrag) ! {
					match fault {
						'cancel' { c.end(true) }
						'close' { b.close()! }
						'callback' { return error('private observer detail') }
						else { handle.screenshot()! }
					}
				}
			) or {
				assert err.msg() == page_unavailable
				rejected = true
			}
		}
		assert rejected
		assert b.viewport() == initial
		assert d.seen.last().action == 'close'
		b.close()!
		if _ := b.open('/') {
			assert false
		}
		assert d.seen.filter(it.action == 'close').len == 1
		c.end(false)
	}
}

fn test_drag_inspection_rejects_reentry_and_retires_all_copies() ! {
	c := new_case_waits('held drag')
	defer { c.end(false) }
	mut d := &Controls{}
	d.answers['box'] = json2.encode(BrowserBox{10, 10, 5, 5})
	d.answers['text'] = 'held'
	b := d.browser(c, new_page_errors(false, ''), Viewport{})!
	defer { b.close() or {} }
	b.drag('#tile', 100, 100, held: fn [mut d] (handle HeldDrag) ! {
		d.captured << handle
		d.during = fn [handle] (req BrowserRequest) {
			if req.action == 'text' {
				if _ := handle.screenshot() { assert false }
			}
		}
		assert handle.text('#entry')! == 'held'
		handle.screenshot()!
	})!
	assert d.seen.filter(it.action == 'screenshot').len == 1
	assert d.seen.last().action == 'mouse_up'
	if _ := d.captured.first().text('#entry') { assert false }
	assert d.seen.last().action == 'mouse_up'
}

fn test_controls_command_budget_reserves_the_release() ! {
	c := new_case_waits('limit')
	defer { c.end(false) }
	mut d := &Controls{}
	d.answers['box'] = json2.encode(BrowserBox{10, 10, 5, 5})
	d.answers['text'] = 'held'
	b := d.browser(c, new_page_errors(false, ''), Viewport{})!
	mut p := b.state
	p.number = 4096 - 22
	b.drag('#tile', 100, 100,
		held: fn (handle HeldDrag) ! {
			for _ in 0 .. 8 {
				assert handle.text('#indicator')! == 'held'
			}
			if _ := handle.screenshot() {
				assert false
			}
		}
	)!
	assert d.seen.last().action == 'mouse_up'
	assert d.seen.last().sequence == 4096
	if _ := b.drag('#tile', 100, 100) {
		assert false
	}
	b.close()!
	assert d.seen.last().action == 'close'
	assert d.seen.last().sequence == 4097
	assert contracts.browser_probe(false, 0, 0) == 2
	assert contracts.browser_probe(false, 7999, 499) == 0
	assert contracts.browser_probe(true, 7999, 499) == 1
	assert contracts.browser_probe(true, 8000, 0) == 0
}

struct PickerContact {
	box   BrowserBox
	point BrowserPoint
}

struct BrowserPickers {
	revision string
	keys     []BrowserKeystroke
	contacts []PickerContact
}

fn test_browser_plugin_control_reference() ! {
	data := $embed_file('@VMODROOT/hashish/testing/testdata/pi-browser-pickers.json').to_string()
	rows := json2.decode[BrowserPickers](data, strict: true)!
	assert rows.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert rows.keys.len == 31 && rows.contacts.len == 4
	c := new_case_waits('picker')
	defer { c.end(false) }
	mut d := &Controls{}
	b := d.browser(c, new_page_errors(false, ''), Viewport{390, 844, true, false})!
	defer { b.close() or {} }
	for row in rows.keys {
		b.press(row.key,
			alt:   row.modifiers & 1 != 0
			ctrl:  row.modifiers & 2 != 0
			meta:  row.modifiers & 4 != 0
			shift: row.modifiers & 8 != 0
		)!
		pair := d.seen[d.seen.len - 2..].clone()
		assert pair.map(it.action) == ['key_down', 'key_up']
		assert pair[0].value == pair[1].value
		assert json2.decode[BrowserKeystroke](pair[0].value, strict: true)! == row
	}
	d.answers['settled'] = '{"found":true,"animations":0,"opaque":true,"hit":true}'
	for row in rows.contacts {
		d.answers['box'] = json2.encode(row.box)
		at := d.seen.len
		b.tap('#tile')!
		b.press_mouse('#tile',
			held: fn (mouse HeldDrag) ! {
				mouse.screenshot()!
			}
		)!
		b.hover('#tile')!
		sent := d.seen[at..].clone()
		assert sent.map(it.action) == ['settled', 'box', 'touch_start', 'touch_end', 'box', 'mouse_down',
			'screenshot', 'mouse_up', 'box', 'mouse_hover']
		for i in [2, 5, 7, 9] {
			assert json2.decode[BrowserPoint](sent[i].value, strict: true)! == row.point
		}
	}
	b.insert_text('東京')!
	assert d.seen.last().value == '東京'
	assert d.seen.last().action == 'insert_text'
	before := d.seen.len
	for bad in ['', 'Ctrl+k', 'Arrowdown', 'Run', 'é', '\x00'] {
		if _ := b.press(bad) {
			assert false
		}
	}
	if _ := b.insert_text('a\x00b') {
		assert false
	}
	if _ := b.insert_text('a'.repeat(4097)) {
		assert false
	}
	assert before == d.seen.len
}

fn test_browser_device_state_and_accessibility_value_limits() ! {
	c := new_case_waits('source')
	defer { c.end(false) }
	mut d := &Controls{}
	b := d.browser(c, new_page_errors(false, ''), Viewport{})!
	defer { b.close() or {} }
	if _ := b.tap('#entry') {
		assert false
	}
	assert d.seen.len == 1
	d.answers['element'] = json2.encode(BrowserElement{})
	assert b.element('#missing')! == BrowserElement{}
	d.answers['element'] = json2.encode(BrowserElement{true, true, false, false, 'Title', 'one'})
	d.during = fn [mut d] (r BrowserRequest) {
		if r.action == 'element' {
			d.observations++
			if d.observations == 2 {
				d.answers['element'] = json2.encode(BrowserElement{true, true, true, false, 'Title', 'two'})
			}
		}
	}
	result := b.wait_for('#entry', fn (view BrowserElement) bool { return view.focused })!
	assert result.value == 'two' && d.observations == 2
	d.during = fn (_ BrowserRequest) {}
	for bad in [json2.encode(BrowserElement{false, true, false, false, '', ''}),
		json2.encode(BrowserElement{false, false, false, false, 'hidden', ''}),
		'{"found":true,"visible":"true","focused":false,"disabled":false,"text":"","value":""}',
		'{"found":true,"visible":true,"focused":false,"disabled":false,"text":0,"value":""}'] {
		d.answers['element'] = bad
		if _ := b.element('#entry') {
			assert false
		}
	}
	d.answers['element'] = json2.encode(BrowserElement{})
	nodes := [AccessibleNode{'button', 'Models', '', false},
		AccessibleNode{'textbox', 'Search', 'query', true}]
	d.answers['accessibility'] = json2.encode(nodes)
	assert b.accessibility()! == nodes
	for bad in ['{}', '[1]', '[{"role":"button","name":"Private","value":"","focused":1}]',
		'[{"role":"button","name":"a","name":"b","value":"","focused":true}]',
		'[{"role":"button","url":"private","value":"","focused":true}]',
		json2.encode([]AccessibleNode{len: 257})] {
		d.answers['accessibility'] = bad
		if _ := b.accessibility() {
			assert false
		}
	}
	if _ := b.wait_for('#entry', fn [b] (_ BrowserElement) bool {
		b.close() or { panic(err) }
		return true
	}) {
		assert false
	}
	assert d.seen.last().action == 'close'
}

fn test_browser_element_wait_reports_only_the_call_site_on_case_end() ! {
	c := new_case_waits('site')
	mut d := &Controls{}
	page := d.browser(c, new_page_errors(false, ''), Viewport{})!
	defer { page.close() or {} }
	d.answers['element'] = json2.encode(BrowserElement{true, true, true, false, 'private', 'test'})
	done := chan WaitReport{cap: 1}
	if _ := page.wait_for('#private', fn [c, done] (_ BrowserElement) bool {
		done <- c.end(true)
		return true
	}, at: @FILE_LINE) {
		assert false
	}
	assert done.len == 1
	report := <-done
	assert report.waits.len == 2
	assert report.waits[1].contains('browser_controls_test.v:')
	assert !report.summary().contains('private')
	assert d.seen.filter(it.action == 'element').len == 1
}

fn test_browser_uncertain_key_press_cannot_continue_and_taps_reserve_release() ! {
	for fault in ['key_down', 'stale-key_up', 'other-key_up', 'touch_end', 'mouse_up', 'leave',
		'capacity'] {
		c := new_case_waits('closed')
		mut d := &Controls{ fault: fault }
		b := d.browser(c, new_page_errors(false, ''), Viewport{390, 844, true, false})!
		d.answers['settled'] = '{"found":true,"animations":0,"opaque":true,"hit":true}'
		d.answers['box'] = json2.encode(BrowserBox{0, 0, 180, 65})
		mut failed := false
		match fault {
			'capacity' {
				mut p := b.state
				p.number = 4093
				if _ := b.tap('#tile') {
					assert false
				}
				assert d.seen.len == 1
				b.press('Tab')!
				if _ := b.press('Tab') {
					assert false
				}
				assert d.seen.last().action == 'key_up'
				b.close()!
				failed = true
			}
			'leave' {
				b.leave() or {
					failed = true
					[]string{}
				}
			}
			'touch_end' { b.tap('#tile') or { failed = true } }
			'mouse_up' { b.press_mouse('#tile') or { failed = true } }
			else { b.press('Tab') or { failed = true } }
		}
		assert failed
		assert d.seen.last().action == 'close'
		if _ := b.open('/w/pi') {
			assert false
		}
		c.end(false)
	}
}

fn test_browser_wheel_coordinates_and_stale_acknowledgement() ! {
	cases := new_case_waits('wheel')
	defer { cases.end(false) }
	mut d := &Controls{}
	b := d.browser(cases, new_page_errors(false, ''), Viewport{ width: 390, height: 844, phone: true })!
	defer { b.close() or {} }
	for bad in [[390, 843, 0, 100], [389, 844, 0, 100], [-1, 0, 1, 0], [0, 0, 0, 0], [0, 0, -4097,
		0]] {
		if _ := b.wheel(bad[0], bad[1], bad[2], bad[3]) {
			assert false
		}
	}
	assert d.seen.len == 1
	b.wheel(389, 843, 0, -100)!
	assert d.seen.last().action == 'mouse_wheel'
	assert json2.decode[BrowserWheel](d.seen.last().value)! == BrowserWheel{389, 843, 0, -100}
	d.fault = 'stale-mouse_wheel'
	if _ := b.wheel(5, 5, 100, 0) {
		assert false
	}
	assert d.seen.last().action == 'close'
	if _ := b.text('#still') {
		assert false
	}
}

fn test_browser_navigation_checks_history_without_leaking_a_command() ! {
	cases := new_case_waits('history')
	defer { cases.end(false) }
	mut d := &Controls{}
	b := d.browser(cases, new_page_errors(false, ''), Viewport{})!
	defer { b.close() or {} }
	d.answers['history'] = '{"index":1,"paths":["/w/pi","/w/pi/next"]}'
	if _ := b.navigate('forward') {
		assert false
	}
	assert d.seen.map(it.action) == ['start', 'history']
	b.navigate('back')!
	assert d.seen.map(it.action) == ['start', 'history', 'history', 'back']
	d.answers['history'] = '{"index":0,"paths":["https://example.invalid"]}'
	if _ := b.navigate('back') {
		assert false
	}
	assert d.seen.last().action == 'history'
}
