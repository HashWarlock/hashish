module testing

import hashish.internal.model { sha }
import json2
import os

@[heap]
struct PaneFixture {
mut:
	grants map[string]i64
	edit   i64 = 1
	closes []string
	calls  []string
	after  fn () = fn () {}
}

fn (mut test PaneFixture) load(_ Actor, script WebScript) WebSetup {
	id := script.plugin
	return WebSetup{
		component: WebComponent{
			view:     fn [id] () !ComponentContent {
				return ComponentContent{
					title: id
					lines: ['<b>review</b> ' + id, 'content of ' + id]
				}
			}
			close:    fn [mut test, id] () { test.closes << id }
			controls: WebControls{
				initial:    'Draft ' + id
				authorize:  fn [test] (_ string) i64 { return test.edit }
				render:     fn (state string) !WebForm {
					return WebForm{
						legend:  'Review'
						summary: state
						fields:  [WebField{ key: 'note', label: 'Notes', value: state, required: true }]
						buttons: [
							WebButton{ key: 'save', label: 'Save' },
							WebButton{ key: 'refresh', label: 'Refresh' },
							WebButton{ key: 'archive', label: 'Archive', disabled: true },
						]
					}
				}
				transition: fn [mut test, id] (state string, action string, fields map[string]string) !string {
					test.calls << id + ' ' + action
					test.after()
					return if action == 'save' { fields['note'] } else { state }
				}
			}
		}
	}
}

fn pane_config(phone bool, focus string) WebPanePlan {
	return WebPanePlan{
		phone:   phone
		focused: focus
		groups:  [
			WebPaneGroup{
				id:      'primary'
				active:  'review'
				pending: 'design'
				end:     'Add a view'
				tabs:    [
					WebPaneSlot{ plugin: 'review', header: ['refresh'], hosted: true, icon: 'R' },
					WebPaneSlot{ plugin: 'design', closable: true, keep: true, unseen: true },
					WebPaneSlot{ plugin: 'restricted', closable: true },
				]
			},
			WebPaneGroup{
				id:     'secondary'
				active: 'delivery'
				end:    'Add a case'
				tabs:   [WebPaneSlot{ plugin: 'delivery', header: ['refresh'], closable: true, keep: true }]
			},
		]
	}
}

fn pane_request(v WebPaneView, pane string, action string, header bool) WebPaneEvent {
	return WebPaneEvent{ layout: v.layout, revision: v.revision, pane: pane, action: action, header: header, kind: 'command' }
}

fn test_signed_page_scopes_replacement_and_recovery() ! {
	host := test_server(Options{})!
	defer { host.close() or {} }
	pages := host.page_plugins(fn (_ Actor) i64 { return 1 })!
	site := host.loopback(ListenerOptions{ objects: pages.objects() })!
	client := site.client('person', 'sam')!
	defer { client.close() }
	mut test := &PaneFixture{
		grants: {
			'review':   i64(1)
			'design':   1
			'delivery': 1
		}
	}
	grant := fn [test] (_ Actor, script WebScript) i64 { return test.grants[script.plugin] }
	builds := ['review', 'design', 'restricted', 'delivery'].map(WebBuild{ plugin: it, digest: sha(it) })
	allow := fn (_ WebScript) bool { return true }
	pages.apply_web(builds, allow)!
	page := pages.mount(client, grant, test.load)!
	defer { page.close() }
	first := pane_config(false, 'delivery')
	view := page.panes(first)!
	assert view.bands.len == 2 && view.bodies.len == 3 && view.bands[1].focused
	assert view.bands[0].tabs.len == 2 && view.bands[0].tabs[1].pending
	assert view.bodies[0].buttons.len == 2 && view.bodies[0].buttons[0].scope == 'view review'
	assert !view.bodies[1].shown && view.bodies[1].lines.len == 0
	raw := json2.encode(view)
	for secret in ['restricted', 'content of design', 'Draft design', 'handle', client.state.token,
		sha('review')] {
		assert !raw.contains(secret)
	}
	fields := {
		'note': 'Approved'
	}
	for e in [pane_request(view, 'design', 'save', false), pane_request(view, 'review', 'save', true),
		pane_request(view, 'review', 'archive', false),
		pane_request(view, 'restricted', 'save', false)] {
		if _ := page.pane_event(e, fields) {
			assert false
		}
	}
	assert test.calls.len == 0
	save := pane_request(view, 'review', 'save', false)
	if _ := page.pane_event(save, {
		'note': client.state.token
	}) {
		assert false
	}
	current := page.panes(first)!
	if _ := page.pane_event(save, fields) {
		assert false
	}
	edit := pane_request(current, 'review', 'save', false)
	assert page.pane_event(edit, fields)!.scope == 'view review'
	if _ := page.pane_event(edit, fields) {
		assert false
	}
	saved := page.panes(first)!
	assert saved.bodies[0].summary == 'Approved'
	assert page.pane_event(pane_request(saved, 'review', 'refresh', true), fields)!.scope == 'pane review'
	focus := page.panes(first)!
	assert page.pane_event(pane_request(focus, '', 'save', false), {
		'note': 'Shipped'
	})!.scope == 'pane delivery'
	phone := page.panes(pane_config(true, 'review'))!
	assert phone.bodies.filter(it.shown).len == 1 && phone.bands.len == 1
	assert phone.bands[0].end == 'Add a view'
	if _ := page.pane_event(pane_request(phone, 'delivery', 'refresh', true), fields) {
		assert false
	}
	assert test.calls == ['review save', 'review refresh', 'delivery save']
	test.grants['review'] = 0
	if _ := page.pane_event(pane_request(phone, 'review', 'refresh', true), fields) {
		assert false
	}
	without := page.panes(pane_config(true, 'review'))!
	assert without.focused == 'delivery' && !json2.encode(without).contains('content of review')
	assert !json2.encode(without).contains('Approved') && json2.encode(without).contains('Shipped')
	assert test.closes == ['review']
	test.grants['review'] = 2
	recovered := page.panes(first)!
	assert recovered.bodies[0].summary == 'Approved'
	test.edit++
	if _ := page.pane_event(pane_request(recovered, 'review', 'save', false), fields) {
		assert false
	}
	next := page.panes(first)!
	pages.apply_web(builds, allow)!
	if _ := page.pane_event(pane_request(next, 'review', 'save', false), fields) {
		assert false
	}
	assert test.calls.len == 3
	if os.getenv('HASHISH_PANE_HOST') == '1' {
		println('HOST ' + json2.encode([view, saved, phone, without, recovered]))
	}
	test.after = fn [client] () { client.close() }
	last := page.panes(first)!
	if _ := page.pane_event(pane_request(last, 'delivery', 'save', false), fields) {
		assert false
	}
	if _ := page.panes(first) {
		assert false
	}
	assert test.calls.len == 4 && host.diagnostics().errors.len == 0
	println('PASS signed pane scopes, hidden controls, credential filtering, single use, regrant, replacement and sign-out')
}
