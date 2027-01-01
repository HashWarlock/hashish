module roommentions

import hashish.internal.model { digest, encode, field, parse_json, sha, str_field }
import json2
import os
import rand
import time

const pixel = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='

struct Fixture {
	started chan bool = chan bool{cap: 1}
	gate    chan bool = chan bool{cap: 1}
	stopped chan bool = chan bool{cap: 1}
mut:
	kind       string = 'person'
	send       bool   = true
	generation i64    = 1
	rotate     bool
	grants     int
	available  []string
	asked      []string
	events     map[string]int
	locations  int
}

fn fixture_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-mentions-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn fixture_scope() Scope {
	return Scope{ product: 'billing', room: rand.uuid_v4(), principal: sha('reviewer'), session: 'robot' }
}

fn fixture_host(mut f Fixture) Host {
	return Host{
		authorize:   fn [mut f] (_ Scope) Grant {
			f.grants++
			return Grant{
				kind:       f.kind
				person:     'ann'
				name:       'Ann'
				member:     true
				send:       f.send
				generation: if f.rotate && f.grants >= 3 { i64(2) } else { f.generation }
				expires_ms: time.now().unix_milli() + 60000
			}
		}
		resolve:     fn [mut f] (r Request) Subject {
			if r.kind !in ['test.note', 'test.throwing', 'test.bulk', 'test.slow', 'test.gated'] {
				return Subject{}
			}
			sub := r.subject.as_map()
			if r.kind == 'test.bulk' {
				return Subject{
					known:      true
					valid:      sub.len == 2 && 'lines' in sub && 'images' in sub
					readable:   true
					generation: 1
				}
			}
			id := str_field(sub, 'id')
			is_note := r.kind == 'test.note'
			return Subject{
				known:      true
				valid:      sub.len == 1 && id != ''
				readable:   !is_note || id in f.available
				generation: 1
				ids:        if is_note {
					{
						'note': id
					}
				} else {
					map[string]string{}
				}
			}
		}
		read:        fn [mut f] (arg Read) !Expansion {
			r := arg.request
			sub := r.subject.as_map()
			id := str_field(sub, 'id')
			match r.kind {
				'test.gated', 'test.slow' {
					f.started <- true
					for !arg.control.stopped() {
						if f.gate.len > 0 { return Expansion{ content: [block('gated')] } }
						time.sleep(time.millisecond)
					}
					f.stopped <- true
					return error('cancelled')
				}
				'test.throwing' {
					if id == 't8' { return error('forbidden') }
					return error('private error text')
				}
				'test.bulk' {
					lines := field(sub, 'lines').int()
					value := block('l\n'.repeat(lines - 1) + 'l')
					mut content := [value, value]
					for _ in 0 .. field(sub, 'images').int() {
						content << json2.Any({
							'type':     json2.Any('image')
							'data':     pixel
							'mimeType': 'image/png'
						})
					}
					return Expansion{ content: content }
				}
				else {
					if id == 'secret' { return Expansion{ content: [block('the secret text')] } }
					if id == 'token' {
						return Expansion{ content: [block('{"password":"hidden"}')] }
					}
					if id == 'bad-tag' {
						return Expansion{
							attributes: {
								'type': 'hijack'
							}
						}
					}
					if id == 'bad-image' {
						return Expansion{
							content: [json2.Any({
								'type':     json2.Any('image')
								'data':     '1234'
								'mimeType': 'image/png'
							})]
						}
					}
					text := if id in ['a', 'b', 'c', 'd', 'e'] && f.available.len == 5 {
						'x'.repeat(51210)
					} else {
						'note ' + id
					}
					return Expansion{ content: [block(text)] }
				}
			}
		}
		rewrite:     fn [mut f] (r Rewrite) ![]json2.Any {
			f.asked << r.text
			match r.text {
				'/swap @A @B' {
					return [json2.Any('B is '), r.parts[3], json2.Any(', A is '), r.parts[1]]
				}
				'/hello' { return [json2.Any('Hello there.')] }
				'/review @A' { return error('private failure') }
				'/inject' { return [note('secret', 'unsafe')] }
				else { return []json2.Any{} }
			}
		}
		location:    fn [mut f] (_ Scope) !Location {
			f.locations++
			return if f.locations == 1 {
				Location{'machine-a', '/a'}
			} else {
				Location{'machine-b', '/b'}
			}
		}
		environment: fn (place Location) !string {
			if place != Location{'machine-a', '/a'} { return error(invalid) }
			return 'env-a'
		}
		report:      fn [mut f] (name string, n int) {
			f.events[name] += n
		}
	}
}

fn note(id string, label string) json2.Any {
	return {
		'kind':    json2.Any('mention')
		'type':    'test.note'
		'label':   label
		'subject': {
			'id': json2.Any(id)
		}
	}
}

fn pinned() !map[string]json2.Any {
	obj := parse_json($embed_file('@VMODROOT/hashish/internal/roommentions/pi-worker.json').to_string())!.as_map()
	assert str_field(obj, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert field(obj, 'rows').as_array().len == 28
	return obj
}

fn expected_entry(raw json2.Any) !json2.Any {
	obj := raw.as_map()
	mut blocks := []json2.Any{}
	for item in obj['model']!.as_array()[0].as_map()['content']!.as_array() {
		n := field(item.as_map(), 'repeatX').int()
		blocks << if n > 0 { block('x'.repeat(n)) } else { item }
	}
	return {
		'kind':  json2.Any('pi.harness.input')
		'data':  obj['data']!
		'model': [json2.Any({
			'role':    json2.Any('user')
			'content': blocks
		})]
	}
}

fn wait_marker(ch chan bool) ! {
	select {
		_ := <-ch {
		}
		3000 * time.millisecond {
			return error('timeout')
		}
	}
}

struct Outcome {
	delivery Delivery
	err      string
}

fn send_trial(w Worker, key string, parts []json2.Any) Outcome {
	got := w.submit(key, parts) or { return Outcome{ err: err.msg() } }
	return Outcome{ delivery: got }
}

fn gated_trial(w Worker, h Host, f &Fixture, key string, parts []json2.Any, cancel bool) !Outcome {
	running := spawn send_trial(w, key, parts)
	wait_marker(f.started)!
	if cancel {
		w.reload(h, 30)!
		wait_marker(f.stopped)!
	} else {
		reloading := spawn w.reload(h, 2000)
		f.gate <- true
		reloading.wait()!
	}
	return running.wait()
}

fn assert_entry(w Worker, id i64, expected json2.Any) ! {
	got := w.store.query({
		'op': json2.Any('entry')
		'id': id
	})!.as_map()['entry']!.as_map()
	for key in ['kind', 'data', 'model'] {
		assert digest(field(got, key)) == digest(field(expected.as_map(), key)), key
	}
}

fn test_worker_replays() ! {
	fix := pinned()!
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	mut count := 0
	for index, item in field(fix, 'rows').as_array() {
		n := index + 1
		if n in [7, 24, 25, 26, 27, 28] { continue }
		row := item.as_map()
		label := str_field(row, 'name')
		mut f := &Fixture{}
		h := fixture_host(mut f)
		scope := fixture_scope()
		w := open(root, scope, h)!
		mut ids := []i64{}
		inputs := row['inputs']!.as_array()
		if n == 3 {
			f.available = ['n1']
			q := row['checks']!.as_array()[0].as_map()
			assert w.check(q['mentions']!.as_array())! == ['readable']
		}
		for j, trial in row['sends']!.as_array() {
			r := trial.as_map()
			f.available = r['readable']!.as_array().map(it.str())
			parts := r['parts']!.as_array()
			key := str_field(r, 'request')
			if n == 23 && j == 1 { w.reload(h, 20)! }
			timer := time.new_stopwatch()
			out := if n in [21, 22] {
				gated_trial(w, h, f, key, parts, n == 22)!
			} else {
				send_trial(w, key, parts)
			}
			if n == 8 {
				assert timer.elapsed().milliseconds() >= 9000
				wait_marker(f.stopped)!
			}
			assert out.err == str_field(r, 'error'), '${n} ${label}: ${out.err}'
			if out.err != '' { continue }
			assert out.delivery.duplicate == (n == 12 && j == 1)
			if out.delivery.duplicate {
				assert out.delivery.entry is json2.Null
				continue
			}
			expected := expected_entry(inputs[ids.len])!
			assert digest(out.delivery.entry) == digest(expected), '${n} ${label}'
			ids << out.delivery.id
			count++
		}
		assert ids.len == inputs.len
		assert w.store.refresh()! == ids.len
		assert f.asked == row['asked']!.as_array().map(it.str())
		assert f.events['pi.mentions.expansions'] == field(row, 'expansions').int()
		assert f.events['pi.mentions.cut'] == field(row, 'cut').int()
		assert f.events['pi.mentions.read_errors'] == int(n == 9)
		assert f.events['pi.mentions.rewrite_errors'] == int(n == 20)
		w.close()
		reopened := open(root, scope, h)!
		if inputs.len > 0 {
			system := reopened.store.query({
				'op': json2.Any('entry')
				'id': 2
			})!.as_map()['entry']!.as_map()
			assert str_field(system, 'kind') == 'pi.system'
			sections := system['model']!.as_array()[0].as_map()['sections']!.as_map()
			assert str_field(sections, 'mentions') == str_field(fix, 'section')
		}
		for j, id in ids { assert_entry(reopened, id, expected_entry(inputs[j])!)! }
		if n == 12 {
			f.available.clear()
			again := reopened.submit('same', [note('n1', 'Plan')])!
			assert again.duplicate && again.entry is json2.Null
			assert reopened.store.refresh()! == 1
		}
		reopened.close()
	}
	assert count == 22
}

fn test_check_permissions_tools_deadline_and_utf8() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	rows := pinned()!['rows']!.as_array()
	mut f := &Fixture{ available: ['n1'] }
	h := fixture_host(mut f)
	scope := fixture_scope()
	w := open(root, scope, h)!
	defer { w.close() }
	q := rows[23].as_map()['checks']!.as_array()[0].as_map()
	assert w.check(q['mentions']!.as_array())! == q['answers']!.as_array().map(it.str())
	f.send = false
	if _ := w.check([]json2.Any{}) {
		assert false
	} else {
		assert err.msg() == denied
	}
	f.send = true
	for kind in rows[24].as_map()['denied']!.as_array() {
		f.kind = kind.str()
		if _ := w.check([]json2.Any{}) {
			assert false
		} else {
			assert err.msg() == denied
		}
		if _ := w.submit('refused', [json2.Any('hi')]) {
			assert false
		}
	}
	f.kind = 'person'
	tools := h.tools_at(scope)!
	assert f.locations == 1 && tools == Tools{Location{'machine-a', '/a'}, 'env-a'}
	direct := rows[6].as_map()['direct']!.as_map()
	item := direct['mentions']!.as_array()[0].as_map()
	value := item['mention']!.as_map()
	part := json2.Any({
		'kind':    json2.Any('mention')
		'type':    value['type']!
		'subject': value['subject']!
		'label':   value['label']!
	})
	call := w.begin(Options{ timeout_ms: 0 })!
	said := h.said(scope, [part])!
	draft := said.draft(h.grant(scope)!, w.read_all(call, said)!)!
	w.finish(call.control)
	placed := draft.entry.as_map()
	assert draft.expansions == 1
	assert str_field(placed['data']!.as_map()['mentions']!.as_array()[0].as_map(), 'outcome') == 'failed'
	actual := placed['model']!.as_array()[0].as_map()['content']!.as_array()
	assert digest(json2.Any(actual[2..])) == digest(item['content']!)
	assert w.store.refresh()! == 0
	mut checked := 0
	for row in rows[26..] {
		for trial in row.as_map()['cuts']!.as_array() {
			r := trial.as_map()
			size := field(r, 'size').int()
			text := if size > 1000 { 'x'.repeat(size) } else { str_field(r, 'text') }
			timer := time.new_stopwatch()
			got := cut_text(text, field(r, 'lines').int(), field(r, 'bytes').int())
			if size > 1000 {
				assert timer.elapsed().milliseconds() < 50
			}
			want := r['result']!.as_map()
			assert got.text == str_field(want, 'text')
			assert got.lines == field(want, 'lines').int() && got.text.len == field(want, 'bytes').int()
			checked++
		}
	}
	assert checked == 7
}

fn test_isolate_bindings_and_fail_closed() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	mut f := &Fixture{ available: ['secret', 'token', 'bad-tag', 'bad-image', '1'] }
	h := fixture_host(mut f)
	scope := fixture_scope()
	w := open(root, scope, h)!
	defer { w.close() }
	for bad in [Scope{ ...scope, room: '../' }, Scope{ ...scope, principal: 'ann' },
		Scope{ ...scope, conversation: 0 }] {
		if _ := open(root, bad, h) {
			assert false
		}
	}
	if _ := w.submit('no', [json2.Any('hi')], cancelled: fn () bool { return true }) {
		assert false
	}
	for id in ['bad-tag', 'bad-image', 'token'] {
		if _ := w.submit(id, [note(id, 'Test')]) {
			assert false, id
		}
	}
	for text in ['', '  ', '{"password":"hidden"}', 'a\x00b', 'a'.repeat(1000001)] {
		if _ := w.submit('blocked', [json2.Any(text)]) {
			assert false
		}
	}
	assert w.store.refresh()! == 0
	injected := w.submit('a', [json2.Any('/inject')])!
	assert injected.expansions == 0 && !encode(injected.entry).contains('secret')
	assert f.events['pi.mentions.rewrite_errors'] == 1
	first := w.submit('b', [json2.Any('😀 '), note('1', '<&"😀')])!
	obj := first.entry.as_map()
	mark := obj['data']!.as_map()['mentions']!.as_array()[0].as_map()
	assert mark['at']!.int() == 3 && mark['end']!.int() == 9
	assert encode(first.entry).contains('&lt;&amp;&quot;')
	for other in [Scope{ ...scope, room: rand.uuid_v4() }, Scope{ ...scope, session: 'fork' },
		Scope{ ...scope, principal: sha('other') }, Scope{ ...scope, product: 'refunds' },
		Scope{ ...scope, conversation: 2 }] {
		actor := open(root, other, h)!
		assert actor.store.refresh()! == 0
		assert !actor.submit('a', [json2.Any('new')])!.duplicate
		actor.close()
	}
	f.grants = 1
	f.rotate = true
	if _ := w.submit('c', [note('1', 'Review')]) {
		assert false
	} else {
		assert err.msg() == denied
	}
	assert w.store.refresh()! == 2
	w.close()
	if _ := w.submit('closed', [json2.Any('hi')]) {
		assert false
	}
}

fn timing(samples []i64) string {
	mut ns := samples.clone()
	ns.sort()
	return json2.encode({
		'warmup':  json2.Any(10)
		'samples': ns.len
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   ns[49]
		'p95Ns':   ns[94]
		'p99Ns':   ns[98]
	})
}

fn test_mention_benchmark() ! {
	if os.getenv('HASHISH_MENTIONS_BENCH') != '1' { return }
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	mut f := &Fixture{ available: ['n1'] }
	w := open(root, fixture_scope(), fixture_host(mut f))!
	defer { w.close() }
	mut sends := []i64{}
	mut retries := []i64{}
	parts := [note('n1', 'Plan')]
	for i in 0 .. 110 {
		key := i.str()
		mut timer := time.new_stopwatch()
		first := w.submit(key, parts)!
		a := timer.elapsed().nanoseconds()
		assert !first.duplicate && first.expansions == 1
		timer.restart()
		next := w.submit(key, parts)!
		b := timer.elapsed().nanoseconds()
		assert next.duplicate && next.entry is json2.Null
		if i >= 10 {
			sends << a
			retries << b
		}
	}
	assert w.store.refresh()! == 110
	println('mention-send ' + timing(sends))
	println('mention-retry ' + timing(retries))
}

fn test_racing_handles_one_receipt_and_no_stale_delivery() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	scope := fixture_scope()
	mut f := &Fixture{}
	mut peer := &Fixture{}
	first := open(root, scope, fixture_host(mut f))!
	defer { first.close() }
	second := open(root, scope, fixture_host(mut peer))!
	defer { second.close() }
	parts := [json2.Any({
		'kind':    json2.Any('mention')
		'type':    'test.gated'
		'label':   'gate'
		'subject': {
			'id': json2.Any('g')
		}
	})]
	pending := spawn send_trial(first, 'race', parts)
	wait_marker(f.started)!
	winner := second.submit('race', [json2.Any('winner')])!
	assert !winner.duplicate
	f.gate <- true
	late := pending.wait()
	assert late.err == '' && late.delivery.duplicate && late.delivery.entry is json2.Null
	assert first.store.refresh()! == 1
	assert_entry(first, winner.id, winner.entry)!
	assert f.events['pi.mentions.expansions'] == 0
	assert first.submit('race', [json2.Any('another')])!.duplicate
	assert !first.submit('second', [json2.Any('different')])!.duplicate
	assert second.submit('second', [json2.Any('retry')])!.duplicate
	assert second.store.refresh()! == 2
}

fn test_typed_append_keeps_wire_limit_and_record_budget() ! {
	root := fixture_root()!
	defer { os.rmdir_all(root) or {} }
	mut f := &Fixture{}
	scope := fixture_scope()
	h := fixture_host(mut f)
	w := open(root, scope, h)!
	defer { w.close() }
	padded := '{"expectedSequence":0,"batches":[[]]}' + ' '.repeat(65536)
	if _ := w.store.commit(padded, fn (_ int, _ i64) {}) {
		assert false
	}
	if _ := w.store.append_input(0, sha('key'), 'prompt', json2.Any({
		'kind': json2.Any('pi.system')
	})) {
		assert false
	}
	oversized := json2.Any({
		'kind':  json2.Any('pi.harness.input')
		'data':  map[string]json2.Any{}
		'model': [block('x'.repeat(4194304))]
	})
	if _ := w.store.append_input(0, sha('key'), 'prompt', oversized) {
		assert false
	}
	assert w.store.refresh()! == 0
	text := 'y'.repeat(100000)
	put := w.submit('key', [json2.Any(text)])!
	assert !put.duplicate
	w.close()
	again := open(root, scope, h)!
	defer { again.close() }
	assert_entry(again, put.id, put.entry)!
	assert again.submit('key', [json2.Any(text)])!.duplicate
}
