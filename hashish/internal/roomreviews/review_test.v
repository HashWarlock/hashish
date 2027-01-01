module roomreviews

import hashish.internal.durable
import hashish.internal.model { encode, parse_json, sha, str_field }
import hashish.internal.roomfs
import json2
import os
import rand
import time

struct AccessProbe {
mut:
	deny   string
	after  int
	checks int
	active bool = true
	epoch  i64  = 1
	seen   []string
}

fn fresh_scope() !Scope {
	dir := os.join_path(os.temp_dir(), 'vroom-review-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	return Scope{dir, 'billing', rand.uuid_v4(), rand.uuid_v4(), 'person', sha('anna')}
}

fn as_actor(s Scope, mut p AccessProbe) !Editor {
	return open(s, fn [mut p] (r Check) Grant {
		p.checks++
		deny := if p.checks >= p.after { p.deny } else { '' }
		return Grant{
			read:       p.active && deny != 'read' && r.product == 'billing'
			allow:      r.action != deny
			epoch:      if deny == 'rotate' { p.epoch + 1 } else { p.epoch }
			home:       deny != 'outside'
			expires_ms: time.now().unix_milli() + if deny == 'expired' { -1 } else { 60000 }
		}
	})!
}

fn turns_for(s Scope, mode string, mut p AccessProbe) !durable.TurnSession {
	return durable.open_turn_session(s.root, s.session, mode, s.product, durable.TurnHost{
		model:     'local'
		version:   1
		authorize: fn [mut p] (action string, id string) bool {
			return p.active && p.deny != 'model' && action == 'model' && id == 'local'
		}
		generate:  fn [mut p] (request json2.Any) !json2.Any {
			for msg in request.as_map()['messages']!.as_array() {
				if str_field(msg.as_map(), 'role') == 'user' {
					content := msg.as_map()['content']!
					if content is []json2.Any {
						assert content.len == 2
						p.seen << content.map(str_field(it.as_map(),'text')).join('\n')
					} else { p.seen << str_field(msg.as_map(), 'content') }
				}
			}
			return {
				'answer': json2.Any('Review received')
			}
		}
	}, [])!
}

fn test_rebase_two_editors_track_notes_and_caret_across_folds() ! {
	s := fresh_scope()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &AccessProbe{}
	anna := as_actor(s, mut p)!
	ben := as_actor(Scope{ ...s, principal: sha('ben') }, mut p)!
	agent := as_actor(Scope{ ...s, kind: 'agent', principal: sha('worker') }, mut p)!
	anna.create('Plan', 'A first and last')!
	id := anna.note('', 1, 2, 7, 'Check A')!
	batch_id := anna.note(id, 1, 12, 16, 'Check B')!
	assert id != batch_id && ben.view()!.notes.len == 0 && agent.view()!.notes.len == 0
	agent.move_caret(1, 2)!
	assert ben.type_at(1, 0, 0, 'New ')! == 2
	assert anna.type_at(1, 16, 16, '!')! == 3
	assert ben.view()!.markdown == 'New A first and last!'
	assert anna.view()!.agent_caret == 6
	agent.edit([roomfs.Edit{ old: 'last', new: 'other' }])!
	ben.type_at(3, 7, 7, '🌊')!
	anna.fold()!
	assert ben.view()!.floor == 5
	if _ := ben.type_at(4, 0, 0, 'stale') {
		assert false
	}
	agent.edit([roomfs.Edit{ old: 'other', new: 'last' }])!
	view := as_actor(s, mut p)!.view()!
	assert view.request == batch_id && view.notes.len == 2
	assert view.notes[0].quote == 'f🌊irst'
	assert view.notes[1].deleted && view.notes[1].quote == ''
	assert view.notes[1].text == 'Check B'
	if _ := anna.note(batch_id, 6, 6, 8, 'split surrogate') {
		assert false
	}
	if _ := ben.type_at(6, 8, 8, 'split') {
		assert false
	}
	p.deny = 'caret'
	assert anna.view()!.agent_caret == -1
	p.deny = ''
	anna.discard(batch_id)!
	assert anna.view()!.request == ''
}

fn test_reopen_after_queue_commit_resends_identical_message_once() ! {
	f := reference()!
	base := fresh_scope()!
	s := Scope{ ...base, document: str_field(f, 'document') }
	defer { os.rmdir_all(s.root) or {} }
	mut p := &AccessProbe{}
	w := as_actor(s, mut p)!
	w.create('Plan & "go"', 'A & B')!
	key := w.note('', 1, 0, 5, '<approved> & "why"')!
	first := turns_for(s, 'create', mut p)!
	d := w.prepare(key)!
	w.enqueue(d, first)!
	first.close()
	// Simulate process loss before a receipt. The document can change
	// while a queue and the sender independently recover.
	w.write(1, 'Updated')!
	fresh := as_actor(s, mut p)!
	assert fresh.view()!.pending && fresh.view()!.request == key
	if _ := fresh.note(key, 2, 0, 2, 'change') {
		assert false
	}
	second := turns_for(s, 'write', mut p)!
	defer { second.close() }
	fresh.send(key, second)!
	fresh.send(key, second)!
	assert fresh.view()!.notes.len == 0
	second.step()!
	assert p.seen.len == 1
	assert encode(fresh.sent_entry(key,second)!.as_map()['data']!.as_map()['drawn']!) == d.message
	assert p.seen[0].starts_with('<sender kind="person"')
	assert p.seen[0].all_after('\n') == str_field(f, 'xml')
	assert p.seen[0].contains('<quote>A &amp; B</quote>')
	assert p.seen[0].contains('<text>&lt;approved&gt; &amp; &quot;why&quot;</text>')
	assert !p.seen[0].contains('Updated') && !p.seen[0].contains(s.principal)
	assert second.view()!.as_map()['submissions']!.as_array().len == 1
	fresh.send(key, second)!
	assert p.seen.len == 1
}

fn test_scope_grant_expiry_recheck_and_atomic_refusal() ! {
	s := fresh_scope()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &AccessProbe{}
	w := as_actor(s, mut p)!
	w.create('Plan', 'Release')!
	key := w.note('', 1, 0, 7, 'Go?')!
	other := as_actor(Scope{ ...s, principal: sha('another') }, mut p)!
	agent := as_actor(Scope{ ...s, kind: 'agent' }, mut p)!
	assert other.view()!.notes.len == 0 && agent.view()!.notes.len == 0
	session := turns_for(s, 'create', mut p)!
	defer { session.close() }
	for actor in [other, agent] {
		if _ := actor.send(key, session) {
			assert false
		}
	}
	for reason in ['read', 'outside', 'expired', 'send'] {
		p.deny = reason
		if _ := w.send(key, session) {
			assert false, reason
		}
	}
	p.deny = ''
	assert !w.view()!.pending
	p.checks = 0
	p.after = 2
	p.deny = 'rotate'
	if _ := w.type_at(1, 0, 0, 'X') {
		assert false
	}
	p.deny = ''
	assert w.view()!.markdown == 'Release'
	if _ := w.edit([roomfs.Edit{ old: 'Release', new: 'Check' },
		roomfs.Edit{ old: 'Missing', new: 'Fail' }]) {
		assert false
	}
	assert w.view()!.revision == 1
	foreign := turns_for(Scope{ ...s, session: rand.uuid_v4() }, 'create', mut p)!
	if _ := w.send(key, foreign) {
		assert false
	}
	foreign.close()
	assert !w.view()!.pending
	d := w.prepare(key)!
	p.active = false
	if _ := w.enqueue(d, session) {
		assert false
	}
	p.active = true
	assert session.view()!.as_map()['submissions']!.as_array().len == 0
	w.send(key, session)!
	session.step()!
	assert p.seen.len == 1
	p.deny = 'send'
	if _ := w.send(key, session) {
		assert false
	}
}

fn reference() !map[string]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/roomreviews/pi-review.json').to_string()
	data := parse_json(raw)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return data
}

fn test_pinned_source_offsets_and_folded_anchor() ! {
	s := fresh_scope()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &AccessProbe{}
	w := as_actor(s, mut p)!
	f := reference()!
	w.create('Rendered', '')!
	assert f['selections']!.as_array().len == 20
	mut rev := 1
	for i, item in f['selections']!.as_array() {
		r := item.as_map()
		src := str_field(r, 'source').repeat(r['repeat']!.int()) + str_field(r, 'tail')
		rev = w.write(rev, 'A\n' + src + '\nZ')!
		before := str_field(r, 'before')
		words := str_field(r, 'selected')
		passage := w.selection(rev, 2, 2 + units(src), words, before, before + words)!
		assert passage.start == 2 + r['start']!.int() && passage.end == 2 + r['end']!.int(), 'range ${i}'
		assert passage.exact == r['exact']!.bool(), 'match ${i}'
	}
	rev = w.write(rev, 'The first ok')!
	key := w.note('', rev, 4, 9, 'Keep')!
	for item in f['moves']!.as_array() {
		r := item.as_map()
		assert units(w.view()!.markdown) == r['units']!.int()
		rev = w.type_at(rev, r['start']!.int(), r['end']!.int(), 'x'.repeat(r['inserted']!.int()))!
		if r['fold']!.bool() { w.fold()! }
		snap := as_actor(s, mut p)!.view()!
		assert snap.request == key && snap.notes.len == 1
		assert snap.notes[0].start == r['lo']!.int() && snap.notes[0].end == r['hi']!.int()
	}
	assert w.view()!.notes[0].deleted
	assert count_before(spaced('banana', false), spaced('ana', false), 3) == 1
}

fn test_server_bytes_and_typing_units_are_separate_and_atomic() ! {
	s := fresh_scope()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &AccessProbe{}
	w := as_actor(s, mut p)!
	f := reference()!
	assert f['boundaries']!.as_array().len == 15
	if _ := w.create('Plan', '€'.repeat(800000)) {
		assert false
	}
	w.create('Plan', 'Small')!
	mut rev := 1
	for item in f['boundaries']!.as_array() {
		r := item.as_map()
		value := str_field(r, 'unit').repeat(r['count']!.int())
		for typing in [false, true] {
			expect := r[if typing { 'typing' } else { 'write' }]!.bool()
			mut accepted := false
			if typing {
				if saved := w.type_at(rev, 0, 5, value) {
					accepted = true
					rev = saved
				}
			} else {
				if saved := w.write(rev, value) {
					accepted = true
					rev = saved
				}
			}
			assert accepted == expect, '${typing} ${value.len}'
			view := w.view()!
			assert view.revision == rev
			assert view.markdown == (if accepted { value } else { 'Small' })
			if accepted { rev = w.write(rev, 'Small')! }
		}
	}
	under := '**x**' + '€'.repeat((2097152 - 5) / 3)
	rev = w.write(rev, under)!
	if _ := w.edit([roomfs.Edit{ old: '**x**', new: 'a'.repeat(20) }]) {
		assert false
	}
	final := w.view()!
	assert final.revision == rev && final.markdown == under
}

fn test_automatic_fold_and_lost_right_boundary() ! {
	s := fresh_scope()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &AccessProbe{}
	w := as_actor(s, mut p)!
	w.create('Note', 'ABC')!
	id := w.note('', 1, 0, 2, 'first')!
	w.type_at(1, 1, 2, '')!
	w.fold()!
	w.type_at(2, 1, 1, 'B')!
	assert w.view()!.notes[0].quote == 'A'
	for rev in 4 .. 131 { w.type_at(rev - 1, 0, 0, 'X')! }
	view := w.view()!
	assert view.floor == 130 && view.notes[0].quote == 'A' && view.request == id
	if _ := w.type_at(129, 0, 0, 'Conflicting') {
		assert false
	}
	assert w.view()!.revision == 130
}

fn timing(ns []i64) json2.Any {
	mut order := ns.clone()
	order.sort()
	return {
		'samples': json2.Any(ns.len)
		'warmup':  10
		'p50Ns':   order[49]
		'p95Ns':   order[94]
		'p99Ns':   order[98]
		'ns':      json2.Any(ns.map(json2.Any(it)))
	}
}

fn test_live_review_benchmark() ! {
	if os.getenv('HASHISH_REVIEW_HOST_BENCH') != '1' { return }
	s := fresh_scope()!
	defer { os.rmdir_all(s.root) or {} }
	mut p := &AccessProbe{}
	a := as_actor(s, mut p)!
	b := as_actor(Scope{ ...s, principal: sha('ben') }, mut p)!
	a.create('Plan', 'Release **ready**.')!
	key := a.note('', 1, 10, 15, 'Approved?')!
	mut writes := []i64{}
	mut rebases := []i64{}
	mut reads := []i64{}
	for i in 0 .. 110 {
		base := i * 2 + 1
		mut timer := time.new_stopwatch()
		a.type_at(base, 0, 0, 'A')!
		first := timer.elapsed().nanoseconds()
		timer.restart()
		b.type_at(base, 18 + 2 * i, 18 + 2 * i, 'B')!
		second := timer.elapsed().nanoseconds()
		timer.restart()
		view := a.view()!
		last := timer.elapsed().nanoseconds()
		assert view.revision == base + 2 && view.request == key
		assert view.notes[0].quote == 'ready' && view.notes[0].start == 11 + i
		if i >= 10 {
			writes << first
			rebases << second
			reads << last
		}
	}
	println(encode(json2.Any({
		'writes':   json2.Any(220)
		'revision': 221
		'write':    timing(writes)
		'rebase':   timing(rebases)
		'read':     timing(reads)
	})))
}
