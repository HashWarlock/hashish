module roomtranscript

import json2
import os
import time

struct ArrivalFixture {
	revision string
	wanted   string
	rows     []ArrivalRow
}

struct ArrivalRow {
	name    string
	session string
	events  []ArrivalEvent
}

struct ArrivalEvent {
	op        string
	refs      map[string]string
	slots     []ArrivalSlot
	entries   []ArrivalEntry
	delivered []ArrivedCall
}

fn test_arrival_replay() ! {
	fixture := json2.decode[ArrivalFixture]($embed_file('testdata/pi-arrivals.json').to_string())!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.rows.len == 10
	mut events, mut calls := 0, 0
	for row in fixture.rows {
		mut a := arrivals(row.session, [fixture.wanted])!
		mut refs := map[string]string{}
		for n, e in row.events {
			mut delivered := []ArrivedCall{}
			match e.op {
				'refs' { refs = e.refs.clone() }
				'live' { delivered = a.live(e.slots)! }
				'items' { delivered = a.items(e.entries, refs)! }
				else { return error('unknown event') }
			}
			assert delivered == e.delivered, '${row.name} / ${n}'
			events++
			calls += delivered.len
		}
	}
	assert events == 47 && calls == 11
	println('Pi arrivals: ${fixture.rows.len} sessions, ${events} events, ${calls} deliveries')
}

fn slot(id string, name string) ArrivalSlot {
	return ArrivalSlot{ id: id, name: name, status: 'running', details: '{"at":1}' }
}

fn result(id i64, call string, name string) ArrivalEntry {
	return ArrivalEntry{ id: id, kind: 'pi.tool-result', call: call, name: name }
}

fn test_validate_before_mutating_and_consume_results_once() ! {
	mut a := arrivals('authorized', ['open'])!
	s := slot('a', 'open')
	t := slot('b', 'open')
	assert a.live([s, t])!.len == 0
	assert a.watching() == 2
	if _ := a.live([t, t]) {
		assert false
	}
	if _ := a.live([slot('a', 'other')]) {
		assert false
	}
	assert a.watching() == 2
	one := result(2, 'a', 'open')
	two := result(3, 'b', 'open')
	refs := {
		'a': '{"x":7}'
		'b': '{}'
	}
	if _ := a.items([two, one], refs) {
		assert false
	}
	assert a.watching() == 2
	got := a.items([one, two], refs)!
	assert got.len == 2 && got[0].args == refs['a'] && got[0].details == s.details
	assert a.watching() == 0
	a.live([s])!
	assert a.items([one, two], refs)!.len == 0
	assert a.watching() == 1
	assert a.items([result(4, 'a', 'other')], refs)!.len == 0
	assert a.watching() == 0
}

fn test_failed_duplicate_and_unrequested_calls() ! {
	mut a := arrivals('authorized', ['open'])!
	script := slot('script', 'codemode')
	failed := ArrivalSlot{ ...slot('script/c1', 'open'), parent: 'script', summary: true, failed: true }
	a.live([])!
	assert a.live([script, failed])!.len == 0
	c := ListedCall{ id: 1, name: 'open', status: 'ok', args: '{"thing":7}' }
	second := ListedCall{ ...c, id: 2 }
	e := ArrivalEntry{
		...result(1, 'script', 'codemode')
		calls: [c, second, second, ListedCall{ ...c, id: 3, name: 'other' }]
	}
	got := a.items([e], {})!
	assert got.len == 1 && got[0].args == c.args
	assert a.watching() == 0
	assert a.items([e], {})!.len == 0
	for text in ['{"thing":', 'false', '1', 'null', '[]', '"text"', '{}[]'] {
		assert object_args(text) == '{}'
	}
}

fn test_dropping_slots_releases_pending_state() ! {
	mut a := arrivals('authorized', ['open'])!
	mut slots := []ArrivalSlot{}
	for i in 0 .. 500 { slots << slot('${i}', 'open') }
	a.live(slots)!
	assert a.watching() == 500
	a.live([])!
	assert a.watching() == 0
	assert a.items([result(1, '2', 'open')], {})!.len == 0
}

fn test_arrival_latency() ! {
	if os.getenv('HASHISH_ARRIVALS_BENCH') != '1' { return }
	mut a := arrivals('authorized', ['open'])!
	live := [slot('one', 'open')]
	refs := {
		'one': '{"file":"demo"}'
	}
	for i in 1 .. 1101 {
		entries := [result(i, 'one', 'open')]
		mut watch := time.new_stopwatch()
		a.live(live)!
		notify := a.items(entries, refs)!
		ns := watch.elapsed().nanoseconds()
		assert notify.len == 1 && a.watching() == 0
		if i > 100 { println('ns,${ns}') }
	}
}
