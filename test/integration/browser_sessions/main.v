module main

// The host receives synthetic actions over stdio. Session cookies and
// fixture origins stay inside the browser adapter.
import hashish.testing
import json2
import os

fn dispatch(q testing.BrowserRequest) !testing.BrowserReply {
	println(json2.encode(q))
	line := os.get_raw_line()
	if line.len !in 1 .. 131073 { return error('Invalid page acknowledgement') }
	return json2.decode[testing.BrowserReply](line, strict: true)!
}

fn main() {
	if os.args.len == 3 && os.args[1] == '--lifetime' && os.args[2] in ['runner', 'plain'] {
		process_driver(os.args[2] == 'runner')!
		return
	}
	if os.args.len == 2 && os.args[1] == '--probes' {
		run_probes()!
		return
	}
	if os.args.len == 2 && os.args[1] == '--world' {
		run_world()!
		return
	}
	if os.args.len == 3 && os.args[1] == '--choices' {
		run_choices(os.args[2])!
		return
	}
	c := testing.new_case_waits('browser')
	defer { c.end(false) }
	a := testing.new_page_errors(true, '')
	b := testing.new_page_errors(false, '')
	desktop := testing.start_browser(c, a, testing.Viewport{}, dispatch)!
	defer { desktop.close() or {} }
	phone := testing.start_browser(c, b, testing.Viewport{ width: 390, height: 844, phone: true, dark: true }, dispatch)!
	defer { phone.close() or {} }
	desktop.open('/w/pi')!
	phone.open('/w/pi')!
	for page in [desktop, phone] {
		page.ready('#identity')!
		assert page.text('#identity')! == 'Signed in'
		assert page.text('#path')! == '/w/pi'
		assert page.text('#storage')! == 'empty'
		page.settled('#tile')!
		page.screenshot()!
	}
	assert desktop.text('#viewport')! == '1280x900 light desktop'
	assert phone.text('#viewport')! == '390x844 dark phone'
	// One V program drives both emulated devices. The adapter keeps the
	// origins, browser process and screenshots outside the V request stream.
	desktop.settled('#tile')!
	assert desktop.box('#tile')! == testing.BrowserBox{32, 256, 120, 60}
	desktop.drag('#tile', 290, 380,
		held: fn (mouse testing.HeldDrag) ! {
			assert mouse.text('#pointer')! == 'held 290,380'
			mouse.screenshot()!
		}
	)!
	assert desktop.text('#pointer')! == 'drop 290,380'
	phone.swipe(92, 286, 270, 430)!
	assert phone.text('#pointer')! == 'swiped 270,430'
	assert desktop.text('#pointer')! == 'drop 290,380'
	desktop.size(390, 844, true)!
	desktop.color_scheme('dark')!
	desktop.navigate('reload')!
	assert desktop.text('#viewport')! == '390x844 dark phone'
	desktop.swipe(92, 286, 255, 400)!
	assert desktop.text('#pointer')! == 'swiped 255,400'
	desktop.settled('#tile')!
	desktop.screenshot()!
	if os.args.len == 3 && os.args[1] == '--visual' { compare_tiles(os.args[2])! }
	desktop.size(1280, 900, false)!
	desktop.color_scheme('light')!
	desktop.navigate('reload')!
	assert desktop.text('#viewport')! == '1280x900 light desktop'
	if _ := desktop.swipe(1, 2, 3, 4) { panic('touch survived resize') }
	desktop.type_text('#input', 'hello')!
	desktop.insert_text('!')!
	assert desktop.element('#input')!.value == 'hello!'
	desktop.press('Backspace')!
	desktop.press('ArrowDown')!
	assert desktop.text('#last')! == 'ArrowDown'
	desktop.press('k', ctrl: true)!
	assert desktop.text('#last')! == 'k'
	desktop.key('enter')!
	assert desktop.text('#echo')! == 'hello'
	assert desktop.element('#missing')! == testing.BrowserElement{}
	assert desktop.text('#missing')! == ''
	assert desktop.accessibility()!.any(it.role == 'textbox' && it.name == 'Search' && it.focused && it.value == 'hello')
	desktop.hover('#watch')!
	assert desktop.text('#tooltip')! == 'Hovering'
	desktop.press_mouse('#watch',
		held: fn (mouse testing.HeldDrag) ! {
			assert mouse.text('#tooltip')! == 'Pressed'
		}
	)!
	assert desktop.text('#tooltip')! == 'Released'
	assert desktop.text('#last')! == 'Enter'
	assert phone.text('#echo')! == ''
	phone.type_text('#input', 'billing')!
	phone.key('escape')!
	assert phone.text('#last')! == 'Escape'
	desktop.click('#next')!
	assert desktop.text('#path')! == '/w/pi/next'
	after := desktop.history()!
	assert after.index >= 1 && after.paths[after.index] == '/w/pi/next'
	desktop.navigate('back')!
	assert desktop.text('#path')! == '/w/pi'
	before := desktop.history()!
	assert before.paths == after.paths && before.index == after.index - 1
	assert before.paths[before.index] == '/w/pi'
	desktop.navigate('forward')!
	assert desktop.text('#path')! == '/w/pi/next'
	desktop.navigate('reload')!
	assert desktop.text('#echo')! == ''
	assert desktop.text('#storage')! == 'hello'
	assert a.errors().len == 0
	desktop.click('#error')!
	desktop.ready('#reported')!
	assert a.errors() == ['fixture error', 'uncaught: Error: fixture exception']
	assert b.errors().len == 0
	phone.navigate('reload')!
	assert phone.text('#storage')! == 'billing'
	phone.allow_warnings('Check the pagehide warning on an intentional read')!
	phone.tap('#watch')!
	button := phone.wait_for('#watch', fn (view testing.BrowserElement) bool {
		return view.visible && !view.disabled && view.text == 'Observing'
	}, at: @FILE_LINE)!
	assert button.found
	assert phone.accessibility()!.any(it.role == 'button' && it.name == 'Observing')
	assert phone.leave()! == ['12:00 warning: unused read']
	assert phone.console_lines().last() == '12:00 warning: unused read'
	assert b.warnings() == ['12:00 warning: unused read'] && b.errors() == []
	blank := phone.history()!
	assert blank.paths[blank.index] == 'about:blank'
	assert a.warnings().len == 0
	assert phone.leave()!.len == 0
	desktop.close()!
	desktop.close()!
	if _ := desktop.text('#path') { panic('closed page was usable') }
	phone.close()!
	reused := testing.start_browser(c, b, testing.Viewport{}, dispatch)!
	defer { reused.close() or {} }
	reused.open('/w/pi')!
	assert reused.text('#storage')! == 'empty'
	reused.close()!
	assert b.errors().len == 0
}
