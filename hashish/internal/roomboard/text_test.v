module roomboard

import hashish.internal.model { digest, field, parse_json, sha, str_field }
import json2
import os
import rand
import time

struct TeamRights {
mut:
	role      string = 'admin'
	epoch     i64    = 1
	session   bool   = true
	send      bool   = true
	title     string = 'A "plan" & <next>'
	checks    int
	switch_at int
}

fn (mut rights TeamRights) service(root string, s Scope) !Host {
	return host(root, s, fn [mut rights] (_ Scope, w string) Authority {
		rights.checks++
		if rights.checks == rights.switch_at { rights.epoch++ }
		return Authority{
			kind:         kind_name
			generation:   rights.epoch
			visible:      true
			role:         rights.role
			display_name: 'Ann'
			title:        rights.title
			session:      if rights.session {
				w
			} else {
				''
			}
			send:         rights.send
		}
	}, fn () i64 { return i64(1000) })!
}

fn primary_scope() Scope {
	return Scope{ product: 'billing', room: rand.uuid_v4(), board: rand.uuid_v4(), principal: sha('Ann'), kind: 'person' }
}

fn label_item() !json2.Any {
	return parse_json('{"id":"t","x":0,"y":0,"w":10,"h":10,"rotation":0,"style":{"color":"blue","stroke":"thin","fill":"none"},"body":{"kind":"text","text":"A🌐BC","size":24}}')!
}

fn test_shared_edits_lineage_and_durable_restart() ! {
	root := os.join_path(os.temp_dir(), 'board-text-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut rights := &TeamRights{}
	s := primary_scope()
	h := rights.service(root, s)!
	for role in ['viewer', 'participant', 'none'] {
		rights.role = role
		if _ := h.hold(s, s.room, true) {
			assert false
		}
	}
	rights.role = 'editor'
	if _ := h.hold(s, rand.uuid_v4(), true) {
		assert false
	}
	ann := h.hold(s, s.room, true)!
	ben := h.hold(Scope{ ...s, principal: sha('Ben') }, s.room, false)!
	ann.edit('add', [label_item()!], 0)!
	a := ann.text_open('t')!
	b := ben.text_open('t')!
	first := a.snapshot()!
	assert first.text == 'A🌐BC' && first.next == 1 && first.lineage == b.snapshot()!.lineage
	if _ := a.splice(2, 0, 0, 'skip') {
		assert false
	}
	if _ := a.splice(1, 0, 4, '') {
		assert false
	}
	if _ := a.splice(1, 0, 0, 'x'.repeat(2000)) {
		assert false
	}
	assert a.splice(1, 1, 1, 'one')!.text == 'AoneBC'
	assert b.splice(1, 4, 0, '!')!.text == 'AoneBC!'
	if _ := b.splice(1, 4, 0, '!') {
		assert false
	}
	assert a.snapshot()!.text == 'AoneBC!'
	assert b.splice(2, 1, 3, 'two')!.text == 'AtwoBC!'
	if _ := a.splice(2, 2, 1, 'conflict') {
		assert false
	} else {
		assert err.msg() == conflict
	}
	fresh := a.snapshot()!
	assert fresh.next == 2 && fresh.text == 'AtwoBC!' && fresh.revision == 4
	assert a.splice(2, 1, 3, 'three')!.text == 'AthreeBC!'
	assert ann.undo(5)!.modified
	assert b.snapshot()!.text == 'AtwoBC!'
	assert ann.redo(6)!.modified
	assert b.snapshot()!.text == 'AthreeBC!'
	rights.role = 'viewer'
	readonly := ben.text_open('t')!
	if _ := readonly.splice(1, 0, 0, 'no') {
		assert false
	}
	assert readonly.snapshot()!.text == 'AthreeBC!'
	readonly.close()
	if _ := readonly.snapshot() {
		assert false
	}
	rights.role = 'admin'
	// The epoch changes between reading the text and opening a write,
	// even though the same person still has permission in the new epoch.
	rights.switch_at = rights.checks + 3
	if _ := b.splice(3, 0, 0, 'denied') {
		assert false
	}
	assert rights.epoch == 2
	assert ann.items()!.revision == 7
	if _ := a.snapshot() {
		assert false
	}
	previous := ann.text_open('t')!
	ann.edit('erase', [json2.Any('t')], 7)!
	if _ := previous.snapshot() {
		assert false
	}
	ben.edit('restore', [json2.Any('t')], 8)!
	if _ := previous.splice(1, 0, 0, 'stale') {
		assert false
	}
	current := ann.text_open('t')!.snapshot()!
	assert current.lineage != first.lineage && current.text == 'AthreeBC!'
	h.close()
	if _ := ben.items() {
		assert false
	}
	next := rights.service(root, s)!
	defer { next.close() }
	opened := next.hold(s, s.room, false)!
	restored := opened.text_open('t')!
	assert restored.snapshot()!.lineage == current.lineage
	assert restored.snapshot()!.text == current.text
	opened.edit('clear', [], 9)!
	assert opened.items()!.items.len == 0
	opened.edit('add', [label_item()!], 10)!
	if _ := restored.snapshot() {
		assert false
	}
	later := opened.text_open('t')!
	assert later.snapshot()!.lineage != current.lineage
	opened.edit('retire', [], 11)!
	if _ := opened.items() {
		assert false
	}
	if _ := later.splice(1, 0, 0, 'after retire') {
		assert false
	}
	if _ := opened.here() {
		assert false
	}
}

fn test_selection_admission_and_session_loss() ! {
	root := os.join_path(os.temp_dir(), 'board-selection-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut rights := &TeamRights{}
	s := primary_scope()
	h := rights.service(root, s)!
	defer { h.close() }
	ann := h.hold(s, s.room, true)!
	agent := h.hold(Scope{ ...s, kind: 'agent', session: rand.uuid_v4() }, s.room, false)!
	link := h.hold(s, rand.uuid_v4(), false)!
	region := '{"x":5,"y":6,"w":20,"h":40}'
	args := parse_json('{"requestId":"ask","region":' + region + ',"note":"</note>&"}')!
	if _ := agent.prepare(args) {
		assert false
	} else {
		assert err.msg() == 'forbidden'
	}
	if _ := link.prepare(args) {
		assert false
	} else {
		assert err.msg() == 'noSession'
	}
	rights.session = false
	if _ := ann.prepare(args) {
		assert false
	} else {
		assert err.msg() == 'noSession'
	}
	rights.session = true
	rights.send = false
	if _ := ann.prepare(args) {
		assert false
	} else {
		assert err.msg() == 'mayNotSend'
	}
	rights.send = true
	for malformed in ['"person":"Ben"', '"board":"other"', '"note":false', '"note":""', '"note":null',
		'"session":"rogue"'] {
		forged := parse_json('{"requestId":"q","region":' + region + ',' + malformed + '}')!
		if _ := ann.prepare(forged) {
			assert false
		}
	}
	p := ann.prepare(args)!
	view := p.ready()!.as_map()
	assert str_field(view, 'requestId') == s.board + ':ask'
	assert str_field(view, 'text') == '<canvas-send board="' + s.board + '" name="A &quot;plan&quot; &amp; &lt;next&gt;">\n<region x="5" y="6" w="20" h="40"/>\n<note>&lt;/note&gt;&amp;</note>\n</canvas-send>'
	assert str_field(view, 'whenBusy') == 'followUp'
	assert str_field(field(view, 'author').as_map(), 'person') == s.principal
	assert str_field(field(view, 'entry').as_map(), 'kind') == 'pi.canvas.send'
	rights.send = false
	if _ := p.ready() {
		assert false
	} else {
		assert err.msg() == 'mayNotSend'
	}
	rights.send = true
	rights.session = false
	if _ := p.ready() {
		assert false
	} else {
		assert err.msg() == 'noSession'
	}
	rights.session = true
	rights.title = 'Other board'
	if _ := p.ready() {
		assert false
	}
	queued := ann.prepare(args)!
	rights.epoch++
	if _ := queued.ready() {
		assert false
	}
	held := ann.prepare(args)!
	ann.release()
	if _ := held.ready() {
		assert false
	}
}

fn board_times(label string, sample []i64) {
	mut ordered := sample.clone()
	ordered.sort()
	println(json2.Any({
		'operation': json2.Any(label)
		'ns':        sample.map(json2.Any(it))
		'p50':       ordered[49]
		'p95':       ordered[94]
		'p99':       ordered[98]
	}).json_str())
}

fn test_performance_live_cache() ! {
	if os.getenv('HASHISH_BOARD_HOST_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'board-perf-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut rights := &TeamRights{}
	s := primary_scope()
	h := rights.service(root, s)!
	defer { h.close() }
	ann := h.hold(s, s.room, true)!
	ben := h.hold(Scope{ ...s, principal: sha('Ben') }, s.room, false)!
	mut items := []json2.Any{}
	for idx in 0 .. 100 {
		items << parse_json('{"id":"r' + idx.str() + '","x":0,"y":0,"w":10,"h":10,"rotation":0,"style":{"color":"blue","stroke":"thin","fill":"none"},"body":{"kind":"rect"}}')!
	}
	ann.edit('add', items, 0)!
	assert ben.items()!.items.len == 100
	ann.look('tab', parse_json('{"viewport":{"x":0,"y":0,"w":800,"h":600},"cursor":null}')!)!
	mut follow := []i64{}
	mut presence := []i64{}
	for i in 0 .. 110 {
		change := parse_json('{"item":"r2","x":' + (i + 1).str() + '}')!
		mut t := time.new_stopwatch()
		receipt := ann.edit('change', [change], -1)!
		assert ann.items()!.revision == receipt.revision
		page := ben.items()!
		elapsed := t.elapsed().nanoseconds()
		assert page.items.len == 100 && field(page.items[2].as_map(), 'x').int() == i + 1
		t.restart()
		assert ben.here()!.viewers.len == 1
		seen := t.elapsed().nanoseconds()
		if i >= 10 {
			follow << elapsed
			presence << seen
		}
	}
	assert h.stats().snapshots == 1 && h.stats().incremental == 110
	board_times('follow', follow)
	board_times('presence', presence)
}

fn test_pi_session_inputs_and_private_dispatch_guard() ! {
	root := os.join_path(os.temp_dir(), 'pi-board-send-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	raw := parse_json($embed_file('@VMODROOT/hashish/internal/roomboard/testdata/pi-board-host.json').to_string())!.as_map()
	sends := field(raw, 'sends').as_array()
	assert sends.len == 2
	mut rights := &TeamRights{ title: 'Flow "v2"' }
	s := Scope{ ...primary_scope(), room: '00000000-0000-4000-8000-000000000002', board: '00000000-0000-4000-8000-000000000001', principal: 'sha256:' + 'a'.repeat(64) }
	h := rights.service(root, s)!
	defer { h.close() }
	a := h.hold(s, s.room, true)!
	p := a.prepare(parse_json('{"region":{"x":1,"y":2,"w":30,"h":40},"note":"Tidy <this> & that","requestId":"s1"}')!)!
	q := a.prepare(parse_json('{"region":{"x":1,"y":2,"w":30,"h":40},"requestId":"s2"}')!)!
	assert digest(p.ready()!) == digest(sends[0])
	assert digest(q.ready()!) == digest(sends[1])
	place := fn [root, s] (folder string, product string, room string, key string, text string, current fn () bool) ! {
		assert folder == root && product == s.product && room == s.room
		assert key.starts_with('canvas:') && current()
		assert text.starts_with('<sender kind="person"') && !text.contains(s.principal)
	}
	first := p.dispatch(place)!
	assert first == p.dispatch(place)!
	assert first != q.dispatch(place)!
	second := Scope{ ...s, board: rand.uuid_v4() }
	other := rights.service(root, second)!
	defer { other.close() }
	b := other.hold(second, s.room, true)!
	r := b.prepare(parse_json('{"region":{"x":1,"y":2,"w":30,"h":40},"requestId":"s2"}')!)!
	assert r.dispatch(place)! != q.dispatch(place)!
	large := b.prepare(parse_json('{"region":{"x":1,"y":2,"w":30,"h":40},"requestId":"s3","note":"' + 'x'.repeat(1024) + '"}')!)!
	if _ := large.dispatch(place) {
		assert false
	}
	if _ := p.dispatch(fn [mut rights] (_ string, _ string, _ string, _ string, _ string, current fn () bool) ! {
		assert current()
		rights.send = false
		assert !current()
		return error('denied')
	}) {
		assert false
	}
	assert !rights.send
}
