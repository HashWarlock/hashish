module main

import crypto.sha256
import hashish.testing

fn version(key string) string {
	return 'sha256:' + sha256.hexhash(key)
}

fn build(key string) testing.WebBuild {
	return testing.WebBuild{ plugin: 'review', digest: version(key) }
}

fn approved(script testing.WebScript) bool {
	return script.plugin == 'review' && script.digest in [version('draft'), version('broken'),
		version('ready')]
}

struct Access {
mut:
	generation i64 = 1
}

fn load_page(_ testing.Actor, script testing.WebScript) testing.WebSetup {
	// The host maps reviewed digests to compiled V callbacks. The browser
	// supplies neither executable text nor a path to the implementation.
	if !approved(script) || script.digest == version('broken') {
		return testing.WebSetup{ failed: ['Review could not start'] }
	}
	status := if script.digest == version('ready') { 'Ready' } else { 'Pending' }
	return testing.WebSetup{
		component: testing.WebComponent{
			view:  fn [status] () !testing.ComponentContent {
				return testing.ComponentContent{ title: 'Checkout review', lines: [status] }
			}
			close: fn () {}
		}
	}
}

fn demo() ! {
	host := testing.test_server(testing.Options{})!
	defer { host.close() or {} }
	mut access := &Access{}
	pages := host.page_plugins(fn [access] (who testing.Actor) i64 {
		return if who.id == 'ann' { access.generation } else { i64(0) }
	})!
	site := host.loopback(testing.ListenerOptions{ objects: pages.objects() })!
	user := site.client('person', 'ann')!
	defer { user.close() }
	pages.apply_web([build('draft')], approved)!
	page := pages.mount(user, fn [access] (who testing.Actor, script testing.WebScript) i64 {
		return if who.id == 'ann' && approved(script) { access.generation } else { i64(0) }
	}, load_page)!
	defer { page.close() }
	first := page.refresh()!
	assert first.markup.contains('Pending') && first.failed.len == 0
	println('Checkout | Release review opened.')
	pages.apply_web([build('broken')], approved)!
	bad := page.refresh()!
	assert bad.reported && bad.markup == first.markup
	assert pages.failures()!.failing == ['review'] && host.diagnostics().errors.len == 1
	println('Update   | The previous view stayed available. The owner reported one failure.')
	pages.apply_web([build('ready')], approved)!
	assert page.refresh()!.markup.contains('Ready')
	assert pages.failures()!.failing.len == 0
	println('Recovery | The revised view opened. The failure cleared.')
	access.generation = 0
	assert page.refresh()!.markup == ''
	println('Access   | The view closed after revocation.')
}

fn main() {
	demo() or {
		eprintln('The page plugin example failed.')
		exit(1)
	}
}
