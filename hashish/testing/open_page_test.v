module testing

import hashish.internal.model
import json2
import os

fn page_reference() !map[string]json2.Any {
	root := model.parse_json($embed_file('@VMODROOT/hashish/testing/testdata/pi-testing.json').to_string())!.as_map()
	assert root['revision']!.str() == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return root
}

@[heap]
struct OpenLog {
mut:
	calls []string
	path  string
}

fn (mut trace OpenLog) replay(scenario string) bool {
	cases := new_case_waits('product')
	defer { cases.end(false) }
	opts := Options{
		plugins: [Plugin{
			name:  'reports'
			start: fn [mut trace] (r Runtime) !Cleanup {
				trace.calls << 'server'
				trace.path = r.dirs.root
				return fn [mut trace] () ! { trace.calls << 'stop' }
			}
		}]
	}
	viewport := Viewport{390, 844, true, true}
	page := if scenario == 'person' {
		PageOptions{ person: 'casey', viewport: viewport }
	} else {
		PageOptions{
			viewport: viewport
			resolve:  fn [mut trace, scenario] (server Host) !string {
				assert server.instance.live()
				trace.calls << 'resolve'
				if scenario == 'denied' { return error('private detail') }
				return 'casey'
			}
		}
	}
	started := open_page(cases, opts, ListenerOptions{}, page, fn [mut trace, scenario] (client LocalClient, r BrowserRequest) !BrowserReply {
		if r.action == 'start' {
			assert client.principal()!.id == 'casey'
			assert r.viewport == Viewport{390, 844, true, true}
			trace.calls << 'sign-in'
		}
		trace.calls << if r.action == 'open' { r.target } else { r.action }
		if r.action == scenario { return error('private detail') }
		return BrowserReply{ page: r.page, sequence: r.sequence, ok: true }
	}) or {
		assert err.msg() == page_unavailable
		return false
	}
	assert started.origin.starts_with('http://127.0.0.1:')
	assert started.person.id == 'casey' && started.person.kind == 'person'
	mut ok := true
	started.open('/w/billing/review') or { ok = false }
	started.close() or { ok = false }
	assert !started.server.instance.live()
	return ok
}

fn test_page_lifecycle_against_pinned_open_page() ! {
	pages := page_reference()!['pages']!.as_array()
	assert pages.len == 6
	for page in pages {
		row := page.as_map()
		name := row['scenario']!.str()
		mut trace := &OpenLog{}
		assert trace.replay(name) == row['ok']!.bool(), name
		assert trace.calls == model.string_list(row, 'calls'), name
		assert trace.path != '' && !os.exists(trace.path)
	}
	println('Matched six Pi openPage lifecycles, including denied identity, startup, navigation and close failures.')
}

fn test_separate_reports_across_server_generations() ! {
	cases := new_case_waits('checkout')
	server := test_server(Options{})!
	defer { server.close() or {} }
	cases.use_server(server)!
	cases.use_server(server)!
	pin := page_reference()!['diagnostics']!.as_map()
	rows := pin['notices']!.as_array()
	assert rows.len == 6
	for i, row in rows {
		pair := row.as_array()
		server.report(ServerIssue{pair[0].str(), pair[1].str()})!
		if i < 2 {
			assert cases.diagnostics().clean()
		}
	}
	captured := server.diagnostics()
	assert captured.waiting == model.string_list(pin, 'waiting')
	assert captured.page_errors == model.string_list(pin, 'page_errors')
	assert captured.errors.len == pin['errors']!.as_array().len
	for i, issue in captured.errors {
		expected := pin['errors']!.as_array()[i].as_map()
		assert issue.kind == expected['kind']!.str() && issue.message == expected['error']!.str()
	}
	assert !cases.diagnostics().clean()
	next := server.restart()!
	defer { next.close() or {} }
	if _ := server.report(ServerIssue{'host', 'late'}) {
		assert false
	}
	cases.use_server(next)!
	assert next.diagnostics() == ServerReport{}
	assert server.diagnostics() == captured
	report := cases.end(true)
	assert report.diagnostics.servers.len == 2
	assert report.diagnostics.servers[0] == captured && report.diagnostics.servers[1] == ServerReport{}
	if _ := cases.use_server(next) {
		assert false
	}
	println('Matched six server reports and preserved separate logs across restart.')
}

fn linked_driver(client LocalClient, r BrowserRequest) !BrowserReply {
	mut text := ''
	mut events := []BrowserEvent{}
	if r.action == 'open' {
		text = client.command('read', r.target)!.str()
		if r.target == '/issue' {
			events << BrowserEvent{'error', 'view unavailable'}
			events << BrowserEvent{'warning', '12:01 warning: stale data'}
		}
	}
	if r.action == 'text' {
		text = client.principal()!.id
		if r.target == '#secret' { text = client.state.token }
		if r.target == '#revoke' {
			events << BrowserEvent{'error', 'must stay private'}
			client.close()
		}
	}
	return BrowserReply{r.page, r.sequence, true, text, events}
}

fn test_linked_pages_share_data_and_isolate_sessions_and_diagnostics() ! {
	server := test_server(Options{
		plugins: [Plugin{
			name:         'read'
			declarations: [Declaration{ kind: .server_commands, items: [Item{ key: 'read', reference: 'review' }] }]
			command:      fn (actor Actor, _ string, args json2.Any) !json2.Any {
				if actor.id != 'owner' { return error(unavailable) }
				return args
			}
		}]
	})!
	defer { server.close() or {} }
	site := server.loopback(ListenerOptions{})!
	cases := new_case_waits('page')
	sibling := new_case_waits('page')
	defer { sibling.end(false) }
	admin := site.link_page(cases, PageOptions{ person: 'owner' }, linked_driver)!
	second := site.link_page(cases, PageOptions{ person: 'owner' }, linked_driver)!
	viewer := site.link_page(cases, PageOptions{ person: 'viewer' }, linked_driver)!
	assert admin.person.sign_in != second.person.sign_in
	if _ := admin.open('https://example.invalid') {
		assert false
	}
	if _ := admin.browser.text('#secret') {
		assert false
	}
	assert viewer.browser.text('#identity')! == 'viewer'
	if _ := viewer.open('/private') {
		assert false
	}
	assert cases.diagnostics().clean()
	admin.open('/issue')!
	assert !cases.diagnostics().clean()
	assert sibling.diagnostics().servers.len == 0 && sibling.diagnostics().pages.len == 0
	admin.close()!
	assert server.instance.live()
	assert second.browser.text('#identity')! == 'owner'
	if _ := second.browser.text('#revoke') {
		assert false
	}
	if _ := second.open('/private') {
		assert false
	}
	next := server.restart()!
	defer { next.close() or {} }
	if _ := viewer.browser.text('#identity') {
		assert false
	}
	assert next.diagnostics() == ServerReport{}
	report := cases.end(true).diagnostics
	assert report.servers.len == 1 && report.pages.len == 3
	assert report.servers[0].page_errors == ['view unavailable']
	assert report.pages[0].errors == ['view unavailable', '12:01 warning: stale data']
	assert report.pages[0].warnings == ['12:01 warning: stale data']
	assert report.pages[1].errors.len == 0 && report.pages[2].errors.len == 0
	println('Linked three authenticated page clients and isolated denials, revocation, warnings and restart.')
}

fn test_reporting_limits_and_teardown() ! {
	server := test_server(Options{})!
	defer { server.close() or {} }
	cases := new_case_waits('limits')
	cases.use_server(server)!
	token := server.token('person', 'owner')!
	if _ := server.report(ServerIssue{'host', 'unexpected ' + token}) {
		assert false
	}
	for issue in [ServerIssue{'missing', 'private'}, ServerIssue{'host', 'Bearer example'},
		ServerIssue{'host', ''}] {
		if _ := server.report(issue) {
			assert false
		}
	}
	for i in 0 .. 1024 {
		server.report(ServerIssue{'apply_waiting', 'waiting ${i}'})!
	}
	assert cases.diagnostics().clean()
	server.report(ServerIssue{'host', 'lost'})!
	assert !cases.diagnostics().clean()
	assert cases.end(false).diagnostics.servers[0].dropped == 1
	other := test_server(Options{})!
	other.on_close(fn () ! { return error('private driver log') })!
	if _ := other.close() {
		assert false
	}
	assert other.diagnostics().errors == [ServerIssue{'host', 'client cleanup failed'}]
}

fn test_failed_page_driver_close_blocks_later_tree_handoff() ! {
	server := test_server(Options{})!
	cases := new_case_waits('close')
	closes := chan bool{cap: 2}
	site := server.loopback(ListenerOptions{})!
	page := site.link_page(cases, PageOptions{ person: 'owner' }, fn [closes] (_ LocalClient, request BrowserRequest) !BrowserReply {
		if request.action == 'close' {
			closes <- true
			return error('private close diagnostic')
		}
		return BrowserReply{ page: request.page, sequence: request.sequence, ok: true }
	})!
	if _ := page.close() {
		assert false
	}
	if _ := server.restart() {
		assert false
	}
	if _ := server.close() {
		assert false
	}
	assert closes.len == 1 && !os.exists(server.runtime.dirs.root)
	report := cases.end(true).diagnostics
	assert !report.clean()
	assert report.servers[0].errors == [ServerIssue{'host', 'client cleanup failed'}]
}
