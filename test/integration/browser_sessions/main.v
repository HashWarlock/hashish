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
		page.screenshot()!
	}
	assert desktop.text('#viewport')! == '1280x900 light desktop'
	assert phone.text('#viewport')! == '390x844 dark phone'
	desktop.type_text('#input', 'hello')!
	desktop.key('enter')!
	assert desktop.text('#echo')! == 'hello'
	assert desktop.text('#last')! == 'Enter'
	assert phone.text('#echo')! == ''
	phone.type_text('#input', 'billing')!
	phone.key('escape')!
	assert phone.text('#last')! == 'Escape'
	desktop.click('#next')!
	assert desktop.text('#path')! == '/w/pi/next'
	desktop.navigate('back')!
	assert desktop.text('#path')! == '/w/pi'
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
	desktop.close()!
	desktop.close()!
	if _ := desktop.text('#path') { panic('closed page was usable') }
	phone.navigate('reload')!
	assert phone.text('#storage')! == 'billing'
	phone.close()!
	reused := testing.start_browser(c, b, testing.Viewport{}, dispatch)!
	defer { reused.close() or {} }
	reused.open('/w/pi')!
	assert reused.text('#storage')! == 'empty'
	reused.close()!
	assert b.errors().len == 0
}
