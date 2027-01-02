module testing

import hashish.internal.model { sha, str_field }

@[heap]
struct EditorTest {
mut:
	grant   i64 = 1
	changes int
	initial string = 'First'
	during  fn ()  = fn () {}
}

fn (mut test EditorTest) setup(_ Actor, _ WebScript) WebSetup {
	return WebSetup{
		component: WebComponent{
			view:     fn () !ComponentContent { return ComponentContent{ title: 'Release' } }
			close:    fn () {}
			controls: WebControls{
				initial:    test.initial
				authorize:  fn [test] (action string) i64 {
					if action == 'save' { return test.grant }
					return 0
				}
				render:     fn (state string) !WebForm {
					return WebForm{
						legend:  'Update review'
						summary: state
						fields:  [WebField{ key: 'note', label: 'Note', value: state, required: true }]
						buttons: [WebButton{ key: 'save', label: 'Save' }]
					}
				}
				transition: fn [mut test] (_ string, _ string, fields map[string]string) !string {
					test.changes++
					test.during()
					return fields['note']
				}
			}
		}
	}
}

fn (page MountedWeb) editor_field(name string) !string {
	frame := page.refresh()!
	form := frame.forms['review'] or { return error('Missing editor') }
	return str_field(form.as_map(), name)
}

fn test_mounted_web_actions_require_current_projection_and_sign_in() ! {
	host := test_server(Options{})!
	defer { host.close() or {} }
	pages := host.page_plugins(fn (_ Actor) i64 { return 1 })!
	site := host.loopback(ListenerOptions{ objects: pages.objects() })!
	client := site.client('person', 'sam')!
	defer { client.close() }
	allow := fn (_ WebScript) bool { return true }
	release := WebBuild{ plugin: 'review', digest: sha('release') }
	pages.apply_web([release], allow)!
	mut test := &EditorTest{}
	grant := fn (_ Actor, _ WebScript) i64 { return 1 }
	page := pages.mount(client, grant, test.setup)!
	defer { page.close() }
	handle := page.editor_field('handle')!
	assert handle == page.editor_field('handle')!
	if _ := page.submit(handle, 'save', {
		'note': client.state.token
	}) {
		assert false
	}
	if _ := page.submit(handle, 'publish', {
		'note': 'bad'
	}) {
		assert false
	}
	assert test.changes == 0
	page.submit(handle, 'save', {
		'note': 'ready'
	})!
	assert page.editor_field('summary')! == 'ready'
	if _ := page.submit(handle, 'save', {
		'note': 'again'
	}) {
		assert false
	}
	next := page.editor_field('handle')!
	test.grant++
	if _ := page.submit(next, 'save', {
		'note': 'expired'
	}) {
		assert false
	}
	assert test.changes == 1
	test.during = fn [pages, release, allow] () {
		pages.apply_web([release], allow) or { panic(err) }
	}
	if _ := page.submit(page.editor_field('handle')!, 'save', {
		'note': 'superseded'
	}) {
		assert false
	}
	assert test.changes == 2
	assert page.editor_field('summary')! == 'ready'
	test.during = fn [client] () { client.close() }
	if _ := page.submit(page.editor_field('handle')!, 'save', {
		'note': 'gone'
	}) {
		assert false
	}
	assert test.changes == 3
	if _ := page.refresh() {
		assert false
	}
	assert host.diagnostics().errors.len == 0
	println('PASS mounted component actions, replay, action reissue, same-release replacement and logout')
}

fn test_fixture_form_projection_rejects_issued_tokens() ! {
	host := test_server(Options{})!
	defer { host.close() or {} }
	pages := host.page_plugins(fn (_ Actor) i64 { return 1 })!
	site := host.loopback(ListenerOptions{ objects: pages.objects() })!
	client := site.client('person', 'sam')!
	defer { client.close() }
	pages.apply_web([WebBuild{ plugin: 'review', digest: sha('release') }], fn (_ WebScript) bool {
		return true
	})!
	mut test := &EditorTest{ initial: client.state.token }
	page := pages.mount(client, fn (_ Actor, _ WebScript) i64 { return 1 }, test.setup)!
	if _ := page.refresh() {
		assert false
	}
	assert !page.lease.current()
	println('PASS fixture credential omitted from form and closed the page')
}
