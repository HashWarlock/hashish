module durable

import hashish.internal.model { digest, field, parse_json, sha, str_field }
import hashish.internal.roomboard
import json2
import os
import rand

struct DrawnLab {
mut:
	active bool   = true
	share  bool   = true
	title  string = 'Flow "v2"'
	name   string = 'Anna & Co.'
}

fn drawn_dir() !string {
	root := os.join_path(os.temp_dir(), 'drawn-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn drawn_session(root string, s roomboard.Scope, mode string) !TurnSession {
	return open_turn_session(root, s.room, mode, s.product, TurnHost{
		model:     'local'
		version:   1
		authorize: fn (key string, id string) bool { return key == 'model' && id == 'local' }
		generate:  fn (req json2.Any) !json2.Any {
			last := field(req.as_map(), 'messages').as_array().last().as_map()
			blocks := field(last, 'content')
			if blocks is []json2.Any {
				assert blocks.len == 2
				assert str_field(blocks[0].as_map(), 'text').starts_with('<sender kind="person"')
				assert str_field(blocks[1].as_map(), 'text').starts_with('<canvas-send board="')
			}
			return {
				'answer': json2.Any('Seen.')
			}
		}
	}, [])!
}

fn drawn_hold(root string, s roomboard.Scope, mut lab DrawnLab) !roomboard.Hold {
	h := roomboard.host(root, s, fn [mut lab] (_ roomboard.Scope, workspace string) roomboard.Authority {
		return roomboard.Authority{
			generation:   1
			kind:         roomboard.kind_name
			role:         'admin'
			visible:      true
			display_name: lab.name
			title:        lab.title
			session:      workspace
			send:         lab.active
			share_sender: lab.share
		}
	}, fn () i64 { return 1234 })!
	return h.hold(s, s.room, true)!
}

fn drawn_submit(t TurnSession, p roomboard.Selection) !string {
	return p.dispatch_entry(fn [t] (root string, product string, room string, key string, draft json2.Any, current fn () bool) ! {
		t.submit_drawn(root, product, room, key, draft, current)!
	})!
}

fn drawn_read(t TurnSession, p roomboard.Selection) !json2.Any {
	return p.read_entry(fn [t] (root string, product string, room string, key string, draft json2.Any, current fn () bool) !json2.Any {
		return t.drawn_entry(root, product, room, key, draft, current)!
	})!
}

fn drawn_scope() roomboard.Scope {
	return roomboard.Scope{ room: rand.uuid_v4(), board: rand.uuid_v4(), product: 'billing', kind: 'person', principal: sha('Anna') }
}

fn test_drawn_replay_scope_and_revision() ! {
	root := drawn_dir()!
	defer { os.rmdir_all(root) or {} }
	s := drawn_scope()
	mut lab := &DrawnLab{}
	h := drawn_hold(root, s, mut lab)!
	defer { h.release() }
	args := parse_json('{"region":{"x":1,"y":2,"w":30,"h":40},"note":"Tidy <this> & that","requestId":"s1"}')!
	p := h.prepare(args)!
	t := drawn_session(root, s, 'create')!
	defer { t.close() }
	other := drawn_session(root, roomboard.Scope{ ...s, product: 'other', room: rand.uuid_v4() }, 'create')!
	defer { other.close() }
	if _ := drawn_submit(other, p) {
		assert false
	}
	if _ := p.dispatch_entry(fn [mut lab, t] (r string, b string, q string, k string, d json2.Any, now fn () bool) ! {
		lab.active = false
		t.submit_drawn(r, b, q, k, d, now)!
	}) {
		assert false
	}
	assert !lab.active
	lab.active = true
	if _ := p.dispatch_entry(fn [mut lab, t] (r string, b string, q string, k string, d json2.Any, now fn () bool) ! {
		lab.share = false
		t.submit_drawn(r, b, q, k, d, now)!
	}) {
		assert false
	}
	assert !lab.share
	lab.share = true
	if _ := p.dispatch_entry(fn [t] (r string, b string, q string, k string, d json2.Any, now fn () bool) ! {
		t.submit_drawn(r, b, q, k, parse_json(d.json_str().replace('Tidy &lt;', 'Forged &lt;'))!, now)!
	}) {
		assert false
	}
	assert t.owner.state.requests.len == 0
	key := drawn_submit(t, p)!
	assert key == drawn_submit(t, p)!
	entry := drawn_read(t, p)!
	assert str_field(entry.as_map(), 'kind') == 'pi.canvas.send'
	assert entry.json_str().contains('Tidy &lt;this&gt; &amp; that')
	assert entry.json_str().contains('Anna &amp; Co.')
	assert entry.json_str().contains(s.principal)
	assert t.owner.state.requests.len == 1
	t.close()
	reopened := drawn_session(root, s, 'write')!
	defer { reopened.close() }
	assert key == drawn_submit(reopened, p)!
	assert digest(entry) == digest(drawn_read(reopened, p)!)
	changed := h.prepare(parse_json(args.json_str().replace('Tidy', 'Alter'))!)!
	if _ := drawn_submit(reopened, changed) {
		assert false
	}
	if _ := drawn_read(reopened, changed) {
		assert false
	}
	assert reopened.owner.state.requests.len == 1
	reopened.step()!
	assert reopened.step()! is json2.Null
	lab.active = false
	if _ := drawn_read(reopened, p) {
		assert false
	}
	if _ := drawn_submit(reopened, p) {
		assert false
	}
}

fn test_drawn_kept_on_abort_and_withdraws_plain_queue() ! {
	root := drawn_dir()!
	defer { os.rmdir_all(root) or {} }
	s := drawn_scope()
	mut lab := &DrawnLab{ share: false }
	h := drawn_hold(root, s, mut lab)!
	defer { h.release() }
	p := h.prepare(json2.Any({
		'region':    json2.Any({
			'x': json2.Any(0)
			'y': 2
			'w': 30
			'h': 40
		})
		'note':      '界'.repeat(4000)
		'requestId': 'after'
	}))!
	t := drawn_session(root, s, 'create')!
	defer { t.close() }
	first := t.submit('before', 'Before', 'followUp')!
	t.submit('plain', 'Discard', 'followUp')!
	key := drawn_submit(t, p)!
	if _ := drawn_read(t, p) {
		assert false
	}
	t.abort_turn(field(first.as_map(), 'runId').i64())!
	assert t.owner.state.queue.rows.len == 1
	assert t.owner.state.requests[1].reason == 'aborted'
	assert t.owner.state.requests[2].reason == ''
	t.close()
	resumed := drawn_session(root, s, 'write')!
	defer { resumed.close() }
	assert drawn_submit(resumed, p)! == key
	resumed.continue_turn('resume', '')!
	entry := drawn_read(resumed, p)!.json_str()
	assert entry.contains('Contributor') && !entry.contains('Anna') && !entry.contains(s.principal)
	assert entry.contains('界'.repeat(4000))
	resumed.step()!
	assert resumed.step()! is json2.Null
	assert resumed.owner.state.queue.rows.len == 0
	assert resumed.owner.state.requests[2].answer > 0
	assert resumed.owner.state.requests[3].answer == resumed.owner.state.requests[2].answer
}

// Compare every request, draft, stored data, author and model part against
// pinned send.test.ts. Pi allocates submission IDs separately from V's
// journal, so compare the retry relationship rather than raw counters.
fn test_original_board_sends() ! {
	src := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-board-send.json').to_string())!.as_map()
	assert str_field(src, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert field(src, 'cases').as_array().len == 6
	rows := field(src, 'trace').as_array()
	assert rows.len == 7
	root := drawn_dir()!
	defer { os.rmdir_all(root) or {} }
	base := drawn_scope()
	t := drawn_session(root, base, 'create')!
	defer { t.close() }
	mut boards := map[string]roomboard.Hold{}
	defer {
		for _, active in boards { active.release() }
	}
	mut issued := map[int]string{}
	for raw in rows {
		row := raw.as_map()
		packet := field(row, 'packet').as_map()
		entry := field(packet, 'entry').as_map()
		data := field(entry, 'data').as_map()
		author := field(packet, 'author').as_map()
		id := str_field(data, 'board')
		scope := roomboard.Scope{ ...base, board: id, principal: str_field(author, 'person') }
		if id !in boards {
			mut lab := &DrawnLab{ name: str_field(author, 'name'), title: str_field(data, 'name') }
			boards[id] = drawn_hold(root, scope, mut lab)!
		}
		h := boards[id] or { return error('Missing board') }
		mut args := {
			'region':    field(field(data, 'selection').as_map(), 'region')
			'requestId': json2.Any(str_field(packet, 'requestId').all_after(':'))
		}
		if field(data, 'note') !is json2.Null { args['note'] = field(data, 'note') }
		p := h.prepare(args)!
		assert digest(p.ready()!) == digest(json2.Any(packet))
		expected := field(row, 'draft')
		key := p.dispatch_entry(fn [t, expected] (r string, b string, q string, k string, d json2.Any, now fn () bool) ! {
			assert digest(d) == digest(expected)
			t.submit_drawn(r, b, q, k, d, now)!
		})!
		num := field(row, 'id').int()
		if field(row, 'placed').bool() {
			assert num !in issued && key !in issued.values()
			issued[num] = key
			t.step()!
		} else {
			assert issued[num] == key
		}
		assert t.step()! is json2.Null
		record := drawn_read(t, p)!.as_map()
		assert str_field(record, 'kind') == 'pi.canvas.send'
		assert digest(field(record, 'data')) == digest(field(field(expected.as_map(), 'entry').as_map(), 'data'))
		parts := field(record, 'model').as_array()
		assert parts.len == 1 && str_field(parts[0].as_map(), 'role') == 'user'
		assert digest(field(parts[0].as_map(), 'content')) == digest(field(expected.as_map(), 'content'))
		assert t.owner.state.requests.len == issued.len
	}
	assert boards.len == 5 && issued.len == 6
	// A visible board still requires Send in the agent's home session.
	mut lab := &DrawnLab{ active: false }
	h := drawn_hold(root, base, mut lab)!
	defer { h.release() }
	view := parse_json('{"region":{"x":1,"y":2,"w":30,"h":40},"requestId":"r1"}')!
	if _ := h.prepare(view) {
		assert false
	} else {
		assert err.msg() == 'mayNotSend'
	}
	linked := roomboard.host(root, base, fn (_ roomboard.Scope, workspace string) roomboard.Authority {
		return roomboard.Authority{ generation: 1, kind: roomboard.kind_name, role: 'viewer', visible: true, send: true, session: workspace }
	}, fn () i64 { return 1234 })!
	defer { linked.close() }
	other := linked.hold(base, rand.uuid_v4(), false)!
	defer { other.release() }
	if _ := other.prepare(view) {
		assert false
	} else {
		assert err.msg() == 'noSession'
	}
	assert t.owner.state.requests.len == 6
}

fn test_drawn_restart_places_kept_batch_before_new_follow_up() ! {
	root := drawn_dir()!
	defer { os.rmdir_all(root) or {} }
	s := drawn_scope()
	mut lab := &DrawnLab{ share: false }
	h := drawn_hold(root, s, mut lab)!
	defer { h.release() }
	host := TurnHost{
		model:     'local'
		version:   1
		follow_up: 'all'
		authorize: fn (key string, id string) bool { return key == 'model' && id == 'local' }
		generate:  fn (request json2.Any) !json2.Any {
			msgs := field(request.as_map(), 'messages').as_array()
			assert msgs.len >= 3
			for i, msg in msgs[msgs.len - 3..] {
				blocks := field(msg.as_map(), 'content').as_array()
				assert blocks.len == 2
				text := str_field(blocks[1].as_map(), 'text')
				assert text.contains('<note>Review ${i}</note>')
				assert text.contains('x="-0.25" y="1.5"')
			}
			return {
				'answer': json2.Any('Batch received.')
			}
		}
	}
	mut parts := []roomboard.Selection{}
	for i in 0 .. 3 {
		parts << h.prepare(parse_json('{"region":{"x":-0.25,"y":1.5,"w":31.125,"h":42.75},"note":"Review ${i}","requestId":"batch-${i}"}')!)!
	}
	t := open_turn_session(root, s.room, 'create', s.product, host, [])!
	defer { t.close() }
	first := t.submit('before', 'Begin', 'followUp')!
	keys := [drawn_submit(t, parts[0])!, drawn_submit(t, parts[1])!]
	t.abort_turn(field(first.as_map(), 'runId').i64())!
	assert t.owner.state.queue.rows.len == 2
	t.close()
	reopened := open_turn_session(root, s.room, 'write', s.product, host, [])!
	defer { reopened.close() }
	third := drawn_submit(reopened, parts[2])!
	assert reopened.owner.state.queue.rows.len == 0
	for i, key in keys {
		assert drawn_submit(reopened, parts[i])! == key
	}
	assert reopened.owner.state.requests.len == 4
	reopened.step()!
	assert reopened.step()! is json2.Null
	assert reopened.answer(third)!.json_str().contains('Batch received.')
	for key in keys {
		assert digest(reopened.answer(key)!) == digest(reopened.answer(third)!)
	}
	reopened.close()
	done := open_turn_session(root, s.room, 'write', s.product, host, [])!
	defer { done.close() }
	assert done.owner.state.requests.len == 4
	assert done.step()! is json2.Null
	assert drawn_submit(done, parts[2])! == third
	for p in parts { drawn_read(done, p)! }
}
