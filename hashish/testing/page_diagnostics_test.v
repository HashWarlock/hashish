module testing

import context
import hashish.internal.model { digest, encode, field, parse_json, sha, str_field, string_list }
import hashish.internal.roomplugins
import json2
import os
import time

fn incident_examples() !map[string]json2.Any {
	path := os.join_path(os.dir(@FILE), 'testdata', 'pi-page-errors.json')
	examples := parse_json(os.read_file(path)!)!.as_map()
	assert str_field(examples, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return examples
}

// Same synthetic script positions as the upstream store tests.
fn example_symbol(url string, line i64, column i64, name string) ?roomplugins.PageLocation {
	origin := 'https://pi.test/_chord/web/'
	mut plugin := ''
	mut at := line
	if url == origin + 'plugins.def.js' {
		plugin = if line < 100 { 'acme' } else { 'beta' }
		if line >= 100 { at -= 99 }
	} else if url.starts_with(origin + 'plugin/') && url.ends_with('.js') {
		plugin = url.all_after_last('/').all_before('.js')
	} else {
		return none
	}
	fn_name := match name {
		'Xc' { 'TitleBarView' }
		'Yd' { 'Row' }
		else { '' }
	}
	return roomplugins.PageLocation{
		plugin:   plugin
		digest:   sha(plugin)
		source:   'web.tsx'
		line:     at
		column:   column
		name:     fn_name
		declared: 'acme.' + plugin
	}
}

fn test_page_errors_replay_store_callbacks() ! {
	traces := field(incident_examples()!, 'traces').as_array()
	assert traces.len == 7
	symbols := roomplugins.PageSymbols{
		scripts: {
			'acme': sha('acme')
			'beta': sha('beta')
		}
		resolve: example_symbol
	}
	for example in traces {
		trace := example.as_map()
		mut book := roomplugins.PageIncidents{}
		mut logs := []string{}
		for item in field(trace, 'steps').as_array() {
			step := item.as_map()
			if 'change' in step {
				edit := field(step, 'change').as_map()
				book.published(roomplugins.PublishedScripts{string_list(edit, 'added'), string_list(edit, 'changed'), string_list(edit, 'removed')})
			} else {
				who := roomplugins.IncidentReporter{str_field(step, 'person'), str_field(step, 'name'), field(step, 'owner').bool()}
				batch := roomplugins.read_incidents(field(step, 'report'))!
				logs << book.report(who, batch.locate(symbols), field(step, 'now').i64())
			}
			assert book.revision() == field(step, 'revision').i64(), str_field(trace, 'name')
		}
		assert logs == string_list(trace, 'logs')
		assert digest(book.snapshot()) == digest(field(trace, 'view')), str_field(trace, 'name') + encode(book.snapshot())
	}
}

struct IncidentSite {
	host    Host
	plugins TestPagePlugins
	site    Loopback
	people  TestThings
	anna    PagePerson
	leo     PagePerson
	kim     PagePerson
	header  string
}

fn incident_site() !IncidentSite {
	ctx := context.background()
	host := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'anna'
			now:  fn () i64 {
				return 1000000
			}
		})!]
	})!
	mut ready := false
	defer { if !ready { host.close() or {} } }
	people := host.things_store(ctx)!
	anna := people.owner(ctx)!
	leo := people.person('Leo', [], '', ctx)!
	kim := people.person('Kim', [], '', ctx)!
	plugins := host.page_plugins(fn [anna] (actor Actor) i64 {
		return if actor.id == anna.person { i64(1) } else { i64(0) }
	})!
	site := host.loopback(ListenerOptions{ objects: plugins.objects() })!
	header := 'Bearer ' + host.token('person', anna.person)!
	ready = true
	return IncidentSite{host, plugins, site, people, anna, leo, kim, header}
}

fn test_page_errors_replay_facet_over_signed_chord() ! {
	trace := field(incident_examples()!, 'server').as_map()
	assert string_list(trace, 'cases').len == 3
	lab := incident_site()!
	defer { lab.host.close() or {} }
	anna := lab.site.client('person', lab.anna.person)!
	defer { anna.close() }
	leo := lab.site.client('person', lab.leo.person)!
	defer { leo.close() }
	kim := lab.site.client('person', lab.kim.person)!
	defer { kim.close() }
	worker := lab.site.client('worker', 's1')!
	defer { worker.close() }
	viewer := lab.site.client('person', lab.anna.person)!
	defer { viewer.close() }
	follow := viewer.follow_page_errors()!
	assert (follow.updates()!.values[0]!).i64() == 0
	if _ := leo.follow_page_errors() {
		assert false
	}
	if _ := leo.hold(incident_reports_name, 1, incident_fingerprint(), {
		'owner': json2.Any(true)
	}) {
		assert false
	}
	// Bind Kim's handle before promotion and keep using the same one.
	handles := {
		'anna': anna.page_error_reporter()!
		'leo':  leo.page_error_reporter()!
		'kim':  kim.page_error_reporter()!
	}
	mut prior := i64(0)
	for item in field(trace, 'steps').as_array() {
		step := item.as_map()
		if 'promote' in step {
			assert str_field(step, 'promote') == 'kim'
			lab.people.set_owner(lab.header, lab.kim.person, true, context.background())!
		} else if 'worker' in step {
			if _ := worker.page_error_reporter() {
				assert false
			}
		} else {
			handle := handles[str_field(step, 'person')] or { return error('missing page') }
			assert handle.call(0, field(step, 'report'))! is json2.Null
		}
		next := field(step, 'revision').i64()
		assert lab.plugins.page_error_revision()! == next
		if next != prior {
			assert (follow.updates()!.values[0]!).i64() == next
		}
		prior = next
	}
	expected := encode(field(trace, 'view')).replace('"anna"', json2.encode(lab.anna.person))
		.replace('"leo"', json2.encode(lab.leo.person)).replace('"kim"', json2.encode(lab.kim.person))
	assert digest(lab.plugins.page_errors()!) == digest(parse_json(expected)!), encode(lab.plugins.page_errors()!)
	assert lab.host.diagnostics().page_errors == string_list(trace, 'logs')
	assert lab.host.diagnostics().errors.len == 0
	lab.people.set_owner(lab.header, lab.kim.person, false, context.background())!
	held := handles['kim']!
	held.call(0, incident_example('demoted')!)!
	rows := field(lab.plugins.page_errors()!.as_map(), 'errors').as_array()
	assert !field(rows.last().as_map(), 'owner').bool()
	lab.people.remove_person(lab.header, lab.kim.person, context.background())!
	if _ := held.call(0, incident_example('gone')!) {
		assert false
	}
	assert lab.plugins.page_error_revision()! == prior + 1
}

fn incident_example(message string) !json2.Any {
	return parse_json('{"page":"p1","errors":[{"kind":"render","message":' + json2.encode(message) +
		',"frames":[{"fn":"Component.Xc","url":"https://pi.test/_chord/web/plugin/acme.js","line":5,"column":1}],"components":[],"count":1}],"counts":[],"dropped":0}')!
}

fn incident_script(s WebScript) bool { return s.plugin == 'acme' }

fn install_incident_resolver(t TestPagePlugins) ! {
	t.map_page_errors(fn (url string, line i64, column i64, name string) ?WebPosition {
		return WebPosition(example_symbol(url, line, column, name) or { return none })
	})!
}

fn test_report_limits_are_per_person_and_build_changes_retire_only_affected_rows() ! {
	lab := incident_site()!
	defer { lab.host.close() or {} }
	guest := lab.site.client('person', lab.leo.person)!
	defer { guest.close() }
	second := lab.site.client('person', lab.leo.person)!
	defer { second.close() }
	anna := lab.site.client('person', lab.anna.person)!
	defer { anna.close() }
	first := guest.page_error_reporter()!
	other := second.page_error_reporter()!
	owner := anna.page_error_reporter()!
	plugins := lab.plugins
	install_incident_resolver(plugins)!
	build := WebBuild{ plugin: 'acme', digest: sha('acme') }
	plugins.apply_web([build], incident_script)!
	input := incident_example('example')!
	for i in 0 .. 60 { first.call(0, input)! }
	other.call(0, input)!
	owner.call(0, input)!
	with_error := plugins.page_errors()!.as_map()
	assert field(with_error, 'dropped').i64() == 1
	row := field(with_error, 'errors').as_array()[0].as_map()
	assert str_field(row, 'plugin') == 'acme'
	assert string_list(row, 'stack') == ['at TitleBarView (acme/web.tsx:5:1)']
	assert field(row, 'count').i64() == 61
	assert field(row, 'owner').bool() == false
	assert lab.host.diagnostics().page_errors.len == 1
	before := plugins.page_error_revision()!
	plugins.apply_web([build], incident_script)!
	plugins.apply_web([WebBuild{ plugin: 'acme', failed: ['failed'] }], incident_script)!
	assert plugins.page_error_revision()! == before
	next := WebBuild{ plugin: 'acme', digest: sha('next') }
	assert plugins.apply_web([next], incident_script)!.changed == ['acme']
	assert plugins.page_error_revision()! == before + 1
	assert field(plugins.page_errors()!.as_map(), 'errors').as_array().len == 0
	// The old digest no longer identifies an approved script.
	owner.call(0, input)!
	left := field(plugins.page_errors()!.as_map(), 'errors').as_array()
	assert left.len == 1 && field(left[0].as_map(), 'plugin') is json2.Null
	plugins.apply_web([], incident_script)!
	assert plugins.page_error_revision()! == before + 2
}

fn test_source_lookup_cannot_publish_after_concurrent_web_change() ! {
	lab := incident_site()!
	defer { lab.host.close() or {} }
	guest := lab.site.client('person', lab.leo.person)!
	defer { guest.close() }
	plugins := lab.plugins
	plugins.apply_web([WebBuild{ plugin: 'acme', digest: sha('acme') }], incident_script)!
	plugins.map_page_errors(fn [plugins] (url string, line i64, column i64, name string) ?WebPosition {
		// Must not deadlock on the page lock and must invalidate the pending report.
		plugins.apply_web([], incident_script) or { return none }
		return WebPosition(example_symbol(url, line, column, name) or { return none })
	})!
	reporter := guest.page_error_reporter()!
	if _ := reporter.call(0, incident_example('stale')!) {
		assert false
	}
	assert plugins.scripts()!.len == 0
	assert plugins.page_error_revision()! == 0
	assert lab.host.diagnostics().page_errors.len == 0
}

fn test_reject_invalid_principals_and_private_text_before_exposing_details() ! {
	lab := incident_site()!
	defer { lab.host.close() or {} }
	phantom := lab.site.client('person', 'fake')!
	defer { phantom.close() }
	if _ := phantom.page_error_reporter() {
		assert false
	}
	for message in ['Bearer unavailable', lab.header.all_after('Bearer ')] {
		guest := lab.site.client('person', lab.leo.person)!
		reporter := guest.page_error_reporter()!
		if _ := reporter.call(0, incident_example(message)!) {
			assert false
		}
		guest.close()
	}
	anna := lab.site.client('person', lab.anna.person)!
	defer { anna.close() }
	secret := lab.header.all_after('Bearer ')
	lab.plugins.apply_web([WebBuild{ plugin: 'acme', digest: sha('acme') }], incident_script)!
	lab.plugins.map_page_errors(fn [secret] (_ string, _ i64, _ i64, _ string) ?WebPosition {
		return WebPosition{ plugin: 'acme', digest: sha('acme'), source: secret, line: 4 }
	})!
	if _ := anna.page_error_reporter()!.call(0, incident_example('private source')!) {
		assert false
	}
	assert lab.plugins.page_error_revision()! == 0
	assert lab.host.diagnostics().page_errors == []
}

fn test_measure_signed_page_errors() ! {
	if os.getenv('HASHISH_PAGE_ERRORS_BENCH') != '1' { return }
	lab := incident_site()!
	defer { lab.host.close() or {} }
	guest := lab.site.client('person', lab.leo.person)!
	defer { guest.close() }
	reporter := guest.page_error_reporter()!
	install_incident_resolver(lab.plugins)!
	lab.plugins.apply_web([WebBuild{ plugin: 'acme', digest: sha('acme') }], incident_script)!
	input := incident_example('example')!
	mut samples := []i64{}
	for i in 0 .. 53 {
		timer := time.new_stopwatch()
		reporter.call(0, input)!
		elapsed := timer.elapsed().nanoseconds()
		if i >= 3 { samples << elapsed }
	}
	assert lab.plugins.page_error_revision()! == 53
	assert lab.host.diagnostics().page_errors.len == 1
	samples.sort()
	println('signed report ' + json2.encode({
		'samples': i64(samples.len)
		'p50Ns':   samples[24]
		'p95Ns':   samples[47]
		'maxNs':   samples.last()
	}))
}

fn diagnostic_browser(cases CaseWaits) !Browser {
	return start_browser(cases, new_page_errors(true, ''), Viewport{}, fn (q BrowserRequest) !BrowserReply {
		mut events := []BrowserEvent{}
		if q.action == 'click' {
			events << BrowserEvent{'exception', 'TypeError: broken\n at Component.Xc (https://pi.test/_chord/web/plugin/acme.js:5:1)'}
			events << BrowserEvent{'warning', 'warning only'}
		}
		return BrowserReply{q.page, q.sequence, true, '', events}
	})!
}

fn wait_for_incident(pages TestPagePlugins, revision i64) ! {
	timer := time.new_stopwatch()
	for pages.page_error_revision()! < revision {
		if timer.elapsed() > 10 * time.second { return error('page collector timed out') }
		time.sleep(10 * time.millisecond)
	}
}

fn test_browser_diagnostics_send_once_after_connect_then_release_on_close() ! {
	lab := incident_site()!
	defer { lab.host.close() or {} }
	install_incident_resolver(lab.plugins)!
	lab.plugins.apply_web([WebBuild{ plugin: 'acme', digest: sha('acme') }], incident_script)!
	client := lab.site.client('person', lab.leo.person)!
	defer { client.close() }
	cases := new_case_waits('page reports')
	defer { cases.end(false) }
	page := diagnostic_browser(cases)!
	defer { page.close() or {} }
	page.collect_page_errors()!
	page.capture_page_error(PageFault{ kind: 'reported', what: 'checkout', message: 'early' })!
	page.click('#run')!
	assert lab.plugins.page_error_revision()! == 0
	page.connect_page_errors(client)!
	if _ := page.connect_page_errors(client) {
		assert false
	}
	page.click('#run')!
	wait_for_incident(lab.plugins, 1)!
	rows := field(lab.plugins.page_errors()!.as_map(), 'errors').as_array()
	assert rows.len == 2
	assert str_field(rows[0].as_map(), 'message') == 'checkout: early'
	assert str_field(rows[1].as_map(), 'message') == 'TypeError: broken'
	assert str_field(rows[1].as_map(), 'plugin') == 'acme'
	assert field(rows[1].as_map(), 'count').i64() == 2
	assert lab.host.diagnostics().page_errors.len == 2
	page.scripts_changed()!
	page.click('#run')!
	wait_for_incident(lab.plugins, 2)!
	assert lab.host.diagnostics().page_errors.len == 2
	assert field(field(lab.plugins.page_errors()!.as_map(), 'errors').as_array()[1].as_map(), 'count').i64() == 3
	source := page.page_diagnostics(false)!
	page.capture_page_error(PageFault{ kind: 'render', message: 'retired' })!
	page.close()!
	assert source.closed && !source.running
	assert source.book.deadline() == 0
	if _ := page.capture_page_error(PageFault{ kind: 'render', message: 'late' }) {
		assert false
	}
	assert lab.plugins.page_error_revision()! == 2
	assert client.principal()!.id == lab.leo.person
}

fn test_browser_reports_cannot_be_rebound_or_outlive_their_sign_in() ! {
	lab := incident_site()!
	defer { lab.host.close() or {} }
	client := lab.site.client('person', lab.leo.person)!
	defer { client.close() }
	owner := lab.site.client('person', lab.anna.person)!
	defer { owner.close() }
	cases := new_case_waits('signed reports')
	defer { cases.end(false) }
	page := diagnostic_browser(cases)!
	defer { page.close() or {} }
	page.connect_page_errors(client)!
	source := page.page_diagnostics(false)!
	client.close()
	select {
		_ := <-source.done {
		}
		10 * time.second {
			return error('reporting task did not stop')
		}
	}
	if _ := page.capture_page_error(PageFault{ kind: 'uncaught', message: 'disconnected' }) {
		assert false
	}
	if _ := page.connect_page_errors(owner) {
		assert false
	}
	assert lab.plugins.page_error_revision()! == 0
	assert lab.host.diagnostics().page_errors.len == 0
}
