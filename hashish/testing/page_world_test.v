module testing

import context
import encoding.hex
import hashish.internal.model { render, str_field }
import json2
import os
import time

struct WorldPin {
	revision string
	digest string
	results []WorldTrace
	attributes [][]string
}

struct WorldTrace {
	role string
	redemption string
	person string
	writes []WorldCall
	paths []string
}

struct WorldCall {
	method string
	args string
	reply string
}

fn world_pin() !WorldPin {
	data := json2.decode[WorldPin]($embed_file('@VMODROOT/hashish/testing/testdata/pi-page-world.json').to_string(),
		strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.results.len == 9 && data.attributes.len == 3 && data.digest.len == 64
	return data
}

@[heap]
struct WorldTraceLog {
	trace WorldTrace
	fault string
mut:
	index int
	closed int
	starts int
	stops int
	dir string
	paths []string
	values string = '[]'
}

fn (mut l WorldTraceLog) options() WorldOptions {
	plugin := Plugin{
		name: 'pi.things'
		things: fn [mut l] (r Runtime) !ThingService {
			l.dir = r.dirs.root
			return ThingService{
				close: fn [mut l] () ! { l.closed++ }
				invoke: fn [mut l] (q ThingRequest, _ context.Context) !string {
					if q.method == 'pi' { return '"pi"' }
					if q.method == 'machineOwner' { return '{"person":"root","name":"Owner"}' }
					assert l.index < l.trace.writes.len
					call := l.trace.writes[l.index]
					l.index++
					if call.method == 'workspace' {
						assert q.method == 'workspaces.one' && q.limit == 1
						assert str_field(thing_args(q.args)!, 'workspace') == thing_json(call.args)!.str()
						if call.reply == 'null' { return '{"items":[]}' }
						if l.fault == 'mismatch' { return '{"items":[{"workspace":"other"}]}' }
						return '{"items":[' + call.reply + ']}'
					}
					assert q.method == call.method
					assert render(thing_json(q.args)!, .canonical) == render(thing_json(call.args)!, .canonical), q.method
					if q.method == l.fault { return error('private fixture error') }
					if l.fault == 'owner' && q.method == 'createPerson' { return '"root"' }
					if l.fault == 'owner' && q.method == 'redeemInvite' {
						return '{"kind":"made","person":"root"}'
					}
					return call.reply
				}
			}
		}
	}
	return WorldOptions{
		role: l.trace.role
		server: Options{
			plugins: [plugin]
			built_in: [Plugin{ name: 'pi.chrome' }, Plugin{ name: 'pi.home' }, Plugin{ name: 'pi.onboarding' }]
		}
	}
}

fn (mut l WorldTraceLog) driver() PageDriver {
	return fn [mut l] (client LocalClient, req BrowserRequest) !BrowserReply {
		mut text := ''
		match req.action {
			'start' {
				l.starts++
				assert client.principal()!.id == l.trace.person
			}
			'probe' { l.paths << req.target }
			'element' { text = json2.encode(BrowserElement{ found: req.target == '#title' }) }
			'close' { l.stops++ }
			'attribute_values', 'sent_frames' { text = l.values }
			'record_frames' {}
			'record_attribute' { assert req.target == 'data-probe-value' }
			else { return error('unexpected call') }
		}
		return BrowserReply{ page: req.page, sequence: req.sequence, ok: true, text: text }
	}
}

fn exercise_store(w StoreWrites, mismatch bool) ! {
	note := w.thing('Notes', 'test.note', '')!
	child := w.workspace('Sprint', w.team, '')!
	person := w.person('Leo', child)!
	assert w.group('Operations', '')! == 'ops'
	party := world_party('person', person)
	w.role(party, 'none', '', note)!
	w.role(party, '', '', note)!
	w.hide(note, '')!
	w.rename(note, 'Archive')!
	if mismatch {
		if _ := w.rename(child, 'Review') { assert false }
	} else {
		w.rename(child, 'Review')!
	}
}

fn test_world_roles_probes_and_server_writes() ! {
	ref := world_pin()!
	mut total := 0
	for row in ref.results {
		cases := new_case_waits('world')
		defer { cases.end(false) }
		mut l := &WorldTraceLog{ trace: row }
		opts := l.options()
		driver := l.driver()
		total += row.writes.len
		w := page_world(cases, opts, driver, context.background()) or {
			assert row.person == '' && row.redemption != 'made'
			assert l.index == row.writes.len
			assert l.starts == 0 && l.closed == 1 && !os.exists(l.dir)
			continue
		}
		defer { w.close() or {} }
		assert row.person != '' && l.starts == 1 && w.team == 'team' && w.pi == 'pi'
		assert w.party == world_party('person', row.person)
		assert w.page.server.instance.plan.plugins.map(it.name) == ['pi.things','pi.test-places']
		w.probe('settings', {})!
		w.probe('list', { 'w': 'child', 'q': 'R&D + 10% / 東京~', 'empty': '' })!
		assert l.paths == row.paths
		w.shows('#title')!
		assert !w.gone('#title')! && w.gone('#missing')!
		if row.role == 'editor' { exercise_store(w.writes, false)! }
		assert l.index == row.writes.len
		w.close()!
		assert !os.exists(l.dir) && l.closed == 1 && l.stops == 1
		if _ := w.probe('settings', {}) { assert false }
		if _ := w.writes.person('Late', '') { assert false }
		assert l.paths == row.paths
	}
	println('Matched 6 signed-in roles, 3 rejected invites, 12 probes and ' + total.str() + ' Things calls.')
}

fn test_world_does_not_publish_a_failed_or_changed_identity() ! {
	ref := world_pin()!
	for i, fault in ['owner','owner','setRole','createInvite','redeemInvite','makeWorkspace'] {
		row := ref.results[if i in [0,3,4] { 1 } else { 4 }]
		c := new_case_waits('setup')
		defer { c.end(false) }
		mut l := &WorldTraceLog{ trace: row, fault: fault }
		if _ := page_world(c, l.options(), l.driver(), context.background()) {
			assert false
		} else {
			assert err.msg() == page_unavailable
		}
		assert l.closed == 1 && !os.exists(l.dir) && l.starts == 0
	}
}

fn test_world_private_queries_and_attribute_capture() ! {
	ref := world_pin()!
	c := new_case_waits('probes')
	defer { c.end(false) }
	mut l := &WorldTraceLog{ trace: ref.results[4], fault: 'mismatch' }
	opts := l.options()
	if _ := page_world(c, WorldOptions{ ...opts, role: 'super' }, l.driver(), context.background()) { assert false }
	assert l.dir == ''
	mut parent := context.background()
	ctx, cancel := context.with_cancel_cause(mut parent)
	w := page_world(c, opts, l.driver(), ctx)!
	defer { w.close() or {} }
	exercise_store(w.writes, true)!
	assert l.index + 1 == l.trace.writes.len
	for key in ['..','//other','../a','https:bad','a?x','a/b','%2e%2e',''] {
		if _ := w.probe(key, {}) { assert false }
		if _ := w.probe('ok', { 'w': key }) { assert false }
	}
	if _ := w.probe('ok', { 'probe': 'other' }) { assert false }
	if _ := w.probe('ok', { 'x': '%'.repeat(1024), 'y': '%'.repeat(1024) }) { assert false }
	if _ := w.page.open('/w/team?probe=hello') { assert false }
	assert l.paths.len == 0
	b := w.page.browser
	for attr in ['onload','style','data-','data-Foo','data-x]','data-' + 'x'.repeat(60)] {
		if _ := b.record_attribute(attr) { assert false }
		if _ := b.attribute_values(attr) { assert false }
	}
	b.record_attribute('data-probe-value')!
	for raw in ['[1]', '["a","a"]','["\\u0000"]','["' + 'x'.repeat(1025) + '"]','{}',
		json2.encode([]string{len:257,init:index.str()})] {
		l.values = raw
		if _ := b.attribute_values('data-probe-value') { assert false }
	}
	for set in ref.attributes {
		l.values = json2.encode(set)
		assert b.attribute_values('data-probe-value')! == set
	}
	w.record_frames()!
	for raw in ['{}', '["zz"]', '["a"]', '[false]', '["' + hex.encode(w.page.client.state.token.bytes()) + '"]',
		'["' + hex.encode('Bearer private'.bytes()) + '"]', json2.encode([]string{len:257,init:'02'})] {
		l.values = raw
		if _ := w.sent_frames() { assert false }
	}
	l.values = '["0201","0302"]'
	assert w.sent_frames()!.map(it.kind) == ['release','call']
	assert w.holds()!.len == 0
	cancel(error('cancelled'))
	if _ := w.writes.hide('x', '') { assert false }
	w.page.client.close()
	if _ := w.holds() { assert false }
	if _ := w.probe('settings', {}) { assert false }
	if _ := b.attribute_values('data-probe-value') { assert false }
	assert l.paths.len == 0
}

fn test_world_probe_timing() ! {
	mut samples := []i64{}
	for _ in 0 .. 30 {
		t := time.new_stopwatch()
		for _ in 0 .. 100 {
			assert world_path('team','list',{'q':'R&D + 10% / 東京~'})! == '/w/team?probe=list&w=team&q=R%26D+%2B+10%25+%2F+%E6%9D%B1%E4%BA%AC%7E'
		}
		samples << t.elapsed().nanoseconds()
	}
	println(json2.encode({'world_probe_100_ns':samples}))
}
