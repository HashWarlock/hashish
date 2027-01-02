module testing

import hashish.internal.roomplugins
import hashish.internal.model { field, parse_json, sha, str_field }
import json2
import os
import net
import time
import hashish.internal.contracts

@[heap]
struct RootRoles {
mut:
	generation i64 = 1
}

struct ReportLab {
	host    Host
	site    Loopback
	plugins TestPagePlugins
	role    &RootRoles
}

fn report_lab() !ReportLab {
	host := test_server(Options{})!
	mut started := false
	defer { if !started { host.close() or {} } }
	mut role := &RootRoles{}
	plugins := host.page_plugins(fn [role] (actor Actor) i64 {
		return if actor.id == 'anna' { role.generation } else { i64(0) }
	})!
	site := host.loopback(ListenerOptions{ objects: plugins.objects() })!
	started = true
	return ReportLab{host, site, plugins, role}
}

fn allow_test_page(s WebScript) bool {
	return s.plugin != 'denied'
}

fn report_args(reason string) json2.Any {
	return {
		'failed': json2.Any([json2.Any({
			'plugin': json2.Any('notes')
			'lines':  [json2.Any(reason)]
		})])
	}
}

fn test_page_report_owners_revision_and_late_replies() ! {
	lab := report_lab()!
	defer { lab.host.close() or {} }
	plugins := lab.plugins
	mut policy := lab.role
	anna := lab.site.client('person', 'anna')!
	defer { anna.close() }
	other := lab.site.client('person', 'anna')!
	defer { other.close() }
	follower := other.follow_plugins()!
	assert (follower.updates()!.values[0]!).i64() == 0
	for kind, id in {
		'worker': 'anna'
		'person': 'leo'
	} {
		guest := lab.site.client(kind, id)!
		if _ := guest.page_reporter() {
			assert false
		}
		if _ := guest.follow_plugins() {
			assert false
		}
		guest.close()
	}
	if _ := anna.hold(page_reports_name, 1, reports_key(page_reports_name), {
		'as': json2.Any('anna')
	}) {
		assert false
	}
	first := anna.page_reporter()!
	args := report_args('not loading')
	first.call(0, args)!
	assert (follower.updates()!.values[0]!).i64() == 1
	build := WebBuild{ plugin: 'notes', digest: sha('a') }
	scripts := [build, WebBuild{ plugin: 'denied', digest: sha('b') }]
	assert plugins.apply_web(scripts, allow_test_page)!.added == ['notes']
	again := other.page_reporter()!
	again.call(0, args)!
	assert plugins.failures()!.revision == 1
	assert lab.host.diagnostics().errors == [ServerIssue{'web_plugin_failed', 'notes'}]
	for bad in [report_args(anna.state.token), report_args('Bearer fixture'),
		parse_json('{"failed":[{"plugin":"notes","lines":[3]}]}')!,
		parse_json('{"failed":[],"owner":true}')!,
		parse_json('{"failed":[{"plugin":"notes","lines":["changed"]},{"plugin":"other","lines":[]}]}')!] {
		if _ := first.call(0, bad) {
			assert false
		}
	}
	assert plugins.failures()!.revision == 1
	assert lab.host.diagnostics().errors.len == 1
	failed := WebBuild{ plugin: 'notes', failed: ['cannot compile'] }
	assert plugins.apply_web([failed], allow_test_page)!.removed.len == 0
	assert plugins.scripts()![0].digest == build.digest
	assert plugins.failures()!.loads.len == 0
	again.call(0, report_args('new problem'))!
	assert plugins.failures()!.revision == 2
	assert lab.host.diagnostics().errors.len == 2
	plugins.apply_web([build], allow_test_page)!
	assert plugins.failures()!.loads[0].lines == ['new problem']
	assert (follower.updates()!.values[0]!).i64() == 3
	plugins.worker_report('web', 'ready', 1, [PluginIssue{ plugin: 'worker', lines: ['other'] }])!
	plugins.worker_report('web', 'ready', 2, [PluginIssue{ plugin: 'worker', lines: ['other'] }])!
	plugins.worker_report('web', 'exited', 1, [])!
	plugins.server_report([PluginIssue{ plugin: 'base', lines: ['busy'] }])!
	assert plugins.failures()!.failing == ['base', 'notes']
	assert (follower.updates()!.values[0]!).i64() == 5
	plugins.worker_report('web', 'exited', 2, [])!
	policy.generation = 0
	if _ := first.call(0, report_args('while revoked')) {
		assert false
	}
	policy.generation = 2
	if _ := again.call(0, report_args('old handle')) {
		assert false
	}
	assert plugins.failures()!.loads[0].lines == ['new problem']
	renewed := anna.page_reporter()!
	renewed.call(0, report_args('restored'))!
	assert plugins.failures()!.loads[0].lines == ['restored']
	assert plugins.apply_web([failed], fn (_ WebScript) bool { return false })!.removed == ['notes']
	assert plugins.scripts()!.len == 0
	plugins.apply_web([], allow_test_page)!
	renewed.call(0, args)!
	assert plugins.failures()!.failing == ['base']
	assert lab.host.diagnostics().errors.len == 3
	renewed.release()!
}

fn test_page_reports_restart_and_overlapping_apply() ! {
	lab := report_lab()!
	mut closed := false
	defer { if !closed { lab.host.close() or {} } }
	plugins := lab.plugins
	incoming := WebBuild{ plugin: 'notes', digest: sha('new') }
	for invalid in [[incoming, incoming], [WebBuild{ plugin: '../hidden', digest: sha('new') }]] {
		if _ := plugins.apply_web(invalid, fn (_ WebScript) bool {
			assert false
			return false
		}) {
			assert false
		}
	}
	if _ := plugins.apply_web([incoming], fn [plugins] (_ WebScript) bool {
		plugins.apply_web([], allow_test_page) or { return false }
		return true
	}) {
		assert false
	}
	assert plugins.scripts()!.len == 0
	plugins.apply_web([incoming], allow_test_page)!
	client := lab.site.client('person', 'anna')!
	reporter := client.page_reporter()!
	reporter.call(0, report_args('lost after restart'))!
	assert plugins.failures()!.loads.len == 1
	client.close()
	lab.host.stop()!
	if _ := plugins.failures() {
		assert false
	}
	new_host := lab.host.restart()!
	closed = true
	defer { new_host.close() or {} }
	reopened := new_host.page_plugins(fn (_ Actor) i64 { return 1 })!
	assert reopened.failures()!.hosts.len == 0
	reopened.apply_web([incoming], allow_test_page)!
	assert reopened.failures()!.loads.len == 0
	if _ := reporter.call(0, report_args('stale')) {
		assert false
	}
}

// Private process protocol for the pinned Chromium tests. The process
// never executes a supplied program. The caller evaluates only its pinned
// test modules in a network-isolated page. V chooses which load to attempt.
fn projection_input() !map[string]json2.Any {
	line := os.get_raw_line()
	if line.len == 0 {
		return {
			'op': json2.Any('quit')
		}
	}
	if line.len > 65536 { return error(unavailable) }
	return parse_json(line.trim_space())!.as_map()
}

fn projection_out(value json2.Any) {
	println(value.json_str())
	flush_stdout()
}

fn invoke_web(_ Actor, script WebScript) WebSetup {
	if script.plugin != 'shell' {
		projection_out({
			'load':   json2.Any(script.plugin)
			'digest': script.digest
		})
		result := projection_input() or { return WebSetup{} }
		if !field(result, 'ok').bool() {
			reasons := roomplugins.failure_lines(str_field(result, 'message'), str_field(result, 'code'), str_field(result, 'unprintable')) or {
				return WebSetup{}
			}
			return WebSetup{ failed: reasons }
		}
	}
	return WebSetup{
		component: WebComponent{
			view:  fn [script] () !ComponentContent {
				return ComponentContent{
					title: if script.plugin == 'shell' {
						'Vroom'
					} else {
						script.plugin
					}
					lines: ['Ready']
				}
			}
			close: fn () {}
		}
	}
}

fn (lab ReportLab) submit_as(actor string, args json2.Any) ! {
	client := lab.site.client('person', actor)!
	defer { client.close() }
	binding := client.page_reporter()!
	binding.call(0, args)!
	binding.release()!
}

fn replay_page_server(lab ReportLab) ! {
	defer { lab.host.close() or {} }
	owner := lab.site.client('person', 'anna') or { return error('Page fixture owner connection failed') }
	defer { owner.close() }
	root := lab.plugins.mount(owner, fn (_ Actor, _ WebScript) i64 { return 1 }, invoke_web) or { return error('Page fixture root registration failed') }
	defer { root.close() }
	for {
		command := projection_input()!
		op := str_field(command, 'op')
		if op in ['quit', 'close'] {
			root.close()
			owner.close()
			lab.host.close() or { return error('Page fixture shutdown failed') }
			projection_out(json2.Any(true))
			return
		}
		mut denied := false
		mut markup := ''
		mut attempts := []string{}
		mut failures := []json2.Any{}
		match op {
			'apply' {
				mut builds := [WebBuild{ plugin: 'shell', digest: sha('shell') }]
				for raw in field(command, 'builds').as_array() {
					item := raw.as_map()
					builds << WebBuild{ plugin: str_field(item, 'plugin'), digest: str_field(item, 'digest'), failed: model.string_list(item, 'failed') }
				}
				lab.plugins.apply_web(builds, allow_test_page) or { return error('Page fixture apply failed') }
			}
			'report' {
				lab.submit_as(str_field(command, 'person'), field(command, 'args')) or { denied = true }
			}
			'mount' {
				frame := root.refresh() or { return error('Page fixture mount failed') }
				assert frame.failed.len == 0 || frame.reported
				markup = frame.markup
				attempts = frame.attempts.filter(it != 'shell')
				for reported in frame.failed {
					value := parse_json(json2.encode(reported))!
					failures << value
				}
			}
			else { return error(unavailable) }
		}
		status := lab.plugins.failures() or { return error('Page fixture failure snapshot failed') }
		mut shown := []json2.Any{}
		for row in status.hosts {
			if row.host.kind == 'web' {
				for issue in row.failed { shown << parse_json(json2.encode(issue))! }
			}
		}
		logged := lab.host.diagnostics().errors.filter(it.kind == 'web_plugin_failed').map(it.message)
		projection_out({
			'denied':   json2.Any(denied)
			'markup':   markup
			'attempts': model.strings_any(attempts)
			'failures': failures
			'shown':    shown
			'revision': status.revision
			'logged':   model.strings_any(logged)
		})
	}
}

// Simulate a page that takes longer than one poll interval to answer,
// then deschedule the only reader across the next polling boundary.
fn test_page_reply_survives_idle_poll_and_late_reader() ! {
	mut listener := net.listen_tcp(.ip, '127.0.0.1:0')!
	defer { listener.close() or {} }
	mut client := net.dial_tcp(listener.addr()!.str())!
	defer { client.close() or {} }
	mut conn := listener.accept()!
	defer { conn.close() or {} }
	net.set_blocking(conn.handle, false)!
	conn.set_read_timeout(2 * time.second)
	assert frame_ready(mut conn, contracts.fixture_poll(0, 0, false))!
	assert conn.read_deadline()! > time.now()
	assert !frame_ready(mut conn, contracts.fixture_poll(1, 0, false))!
	assert client.write_string('reply')! == 5
	assert frame_ready(mut conn, contracts.fixture_poll(1, 0, false))!
	if _ := conn.read_deadline() { assert false }
	time.sleep(225 * time.millisecond)
	mut buf := []u8{len: 5}
	mut pos := 0
	for pos < buf.len {
		n := conn.read(mut buf[pos..])!
		assert n > 0
		pos += n
	}
	assert buf.bytestr() == 'reply'
	assert frame_ready(mut conn, contracts.fixture_poll(1, 1, false))!
	assert conn.read_deadline()! > time.now()
	assert frame_ready(mut conn, contracts.fixture_poll(1, 0, true))!
	assert conn.read_deadline()! > time.now()
}

fn test_plugin_page_pipe() ! {
	if os.getenv('HASHISH_PAGE_REPORTS_PIPE') != '1' { return }
	projection_out(json2.Any(true))
	for {
		command := projection_input()!
		op := str_field(command, 'op')
		if op == 'quit' { break }
		if op != 'start' { return error(unavailable) }
		lab := report_lab() or { return error('Page fixture startup failed') }
		projection_out(json2.Any(true))
		replay_page_server(lab)!
	}
}
