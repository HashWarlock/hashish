module roomboard

import hashish.internal.dashboard
import hashish.internal.model { digest, field, parse_json, sha, str_field }
import json2
import os
import rand

struct Team {
mut:
	role   string = 'admin'
	hidden bool
	gen    i64 = 1
	now    i64 = 1000
}

fn (mut team Team) start(root string, home Scope) !Host {
	return host(root, home, fn [mut team] (s Scope, _ string) Authority {
		name := if s.principal == sha('Ann') {
			'Ann'
		} else if s.principal == sha('Ben') {
			'Ben'
		} else {
			''
		}
		return Authority{ generation: team.gen, kind: kind_name, visible: name != '' && !team.hidden, role: team.role, display_name: name }
	}, fn [mut team] () i64 { return team.now })!
}

fn reference_host() !map[string]json2.Any {
	d := parse_json($embed_file('@VMODROOT/hashish/internal/roomboard/testdata/pi-board-host.json').to_string())!.as_map()
	assert str_field(d, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert field(d, 'cases').as_array().len == 34
	assert str_field(d, 'kind') == kind_name
	return d
}

fn host_scope() Scope {
	return Scope{ product: 'billing', room: rand.uuid_v4(), board: rand.uuid_v4(), principal: sha('Ann'), kind: 'person' }
}

fn board_actor(row json2.Any) string {
	who := str_field(row.as_map(), 'person')
	assert who in [sha('Ann'), sha('Ben')]
	return if who == sha('Ann') { 'Ann' } else { 'Ben' }
}

fn compare_board(page Page, expected json2.Any) {
	mut actual := []json2.Any{}
	for item in page.items {
		m := item.as_map()
		actual << json2.Any([field(m, 'id'), json2.Any(field(m, 'x').int()),
			json2.Any(field(m, 'y').int()), field(m, 'z'), json2.Any(board_actor(field(m, 'author')))])
	}
	assert digest(json2.Any(actual)) == digest(expected)
}

fn host_item(id string, x int, word string) !json2.Any {
	body := if word == '' {
		'{"kind":"rect"}'
	} else {
		'{"kind":"text","text":"' + word + '","size":24}'
	}
	return parse_json('{"id":"' + id + '","x":' + x.str() + ',"y":0,"w":10,"h":10,"rotation":0,"style":{"color":"blue","stroke":"thin","fill":"none"},"body":' + body + '}')!
}

fn test_pi_members_pages_feed_and_text() ! {
	data := reference_host()!
	root := os.join_path(os.temp_dir(), 'pi-host-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut team := &Team{}
	s := host_scope()
	h := team.start(root, s)!
	defer { h.close() }
	ann := h.hold(s, s.room, true)!
	other := Scope{ ...s, principal: sha('Ben') }
	ben := h.hold(other, s.room, false)!
	grants := field(data, 'grants').as_array()
	assert grants.len == 10
	worker := Scope{ ...s, kind: 'agent', session: rand.uuid_v4() }
	for row in grants {
		m := row.as_map()
		who := if str_field(m, 'caller') == 'person' { s } else { worker }
		team.role = str_field(m, 'role')
		team.gen++
		want := field(m, 'members').as_array().map(it.str())
		if want.len == 0 {
			if _ := h.hold(who, s.room, false) {
				assert false
			}
			if _ := ann.members() {
				assert false
			}
			continue
		}
		handle := h.hold(who, s.room, false)!
		assert handle.members()! == want
		if 'clear' !in want {
			if _ := handle.edit('clear', [], 0) {
				assert false
			}
		}
		if 'add' !in want {
			if _ := handle.edit('add', [host_item('x', 0, '')!], 0) {
				assert false
			}
		}
		handle.release()
		if _ := handle.members() {
			assert false
		}
	}
	assert h.stats().holders == 2
	for outsider in [Scope{ ...s, kind: 'server' }, Scope{ ...s, board: rand.uuid_v4() },
		Scope{ ...s, principal: sha('Eve') }] {
		if _ := h.hold(outsider, s.room, false) {
			assert false
		}
	}
	team.hidden = true
	if _ := ann.items() {
		assert false
	}
	team.hidden = false
	team.gen++
	ann.edit('add', [host_item('a', 0, '')!, host_item('b', 100, '')!, host_item('c', 200, '')!,
		host_item('d', 300, '')!], 0)!
	pages := field(data, 'pages').as_array()
	assert pages.len == 4
	for p in pages {
		row := p.as_map()
		args := field(row, 'args').as_map()
		r := field(args, 'region').as_map()
		opts := Read{
			after:  if 'after' in args { field(args, 'after').i64() } else { i64(-1) }
			first:  if 'first' in args { field(args, 'first').int() } else { 5000 }
			region: if 'region' in args {
				?dashboard.BoardRect(dashboard.BoardRect{ x: field(r, 'x').f64(), y: field(r, 'y').f64(), w: field(r, 'w').f64(), h: field(r, 'h').f64() })
			} else {
				none
			}
		}
		result := ann.read(opts)!
		assert result.more == field(row, 'more').int()
		compare_board(result, field(row, 'rows'))
	}
	assert ann.items()!.revision == 1 && ben.items()!.revision == 1
	mut projection := ann.items()!.items[1].as_map()
	mut owner := field(projection, 'author').as_map()
	owner['person'] = sha('Eve')
	projection['x'] = 800
	compare_board(ben.items()!, field(pages[0].as_map(), 'rows'))
	started := h.stats()
	assert started.snapshots == 1
	ben.edit('change', [parse_json('{"item":"b","x":9,"y":9}')!], 1)!
	changes := field(data, 'changes').as_array()
	assert changes.len == 2
	compare_board(ann.items()!, changes[0])
	compare_board(ben.items()!, changes[1])
	assert h.stats().snapshots - started.snapshots == field(data, 'queries').int()
	assert h.stats().incremental == 1
	ann.edit('add', [host_item('t', 5, 'Kickoff')!], 2)!
	v := ann.text_open('t')!
	mut got := [v.snapshot()!.text]
	v.splice(1, 0, 0, 'New ')!
	got << v.snapshot()!.text
	ben.edit('change', [parse_json('{"item":"t","text":"Launch"}')!], 4)!
	got << v.snapshot()!.text
	assert got == field(data, 'words').as_array().map(it.str())
	assert h.stats().incremental == 4
	assert str_field(field(ann.items()!.items[4].as_map(), 'body').as_map(), 'text') == 'Launch'
	// Standalone commits invalidate the shared snapshot. Following an old
	// cache across a skipped revision would otherwise lose the erase.
	external := open(root, s, false, fn (_ Scope) Grant {
		return Grant{ generation: 1, read: true, draw: true }
	})!
	external.edit('erase', [json2.Any('b')], 5)!
	external.close()
	ann.edit('erase', [json2.Any('c')], 6)!
	assert ben.items()!.items.len == 3
	assert h.stats().snapshots == 2
	h.reload()!
	assert ann.items()!.revision == 7 && h.stats().snapshots == 3
	ann.release()
	ben.release()
	assert h.stats().holders == 0
}

fn compare_viewers(h Hold, want json2.Any) ! {
	mut got := []json2.Any{}
	for viewer in h.here()!.viewers {
		v := viewer.as_map()
		got << json2.Any([field(v, 'tab'), json2.Any(board_actor(field(v, 'by'))), field(v, 'name'),
			field(v, 'viewport'), field(v, 'cursor')])
	}
	assert digest(json2.Any(got)) == digest(want)
}

fn test_pi_presence_clock_and_reconnect() ! {
	wants := field(reference_host()!, 'views').as_array()
	assert wants.len == 7
	root := os.join_path(os.temp_dir(), 'pi-presence-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut team := &Team{}
	s := host_scope()
	h := team.start(root, s)!
	defer { h.close() }
	ann := h.hold(s, s.room, true)!
	ben := h.hold(Scope{ ...s, principal: sha('Ben') }, s.room, false)!
	linked := h.hold(s, rand.uuid_v4(), false)!
	look := '{"viewport":{"x":0,"y":0,"w":800,"h":600},"cursor":'
	no_cursor := parse_json(look + 'null}')!
	point := parse_json(look + '{"x":1,"y":2}}')!
	compare_viewers(ann, wants[0])!
	ann.look('same', point)!
	compare_viewers(ann, wants[1])!
	ben.look('same', no_cursor)!
	compare_viewers(ann, wants[2])!
	ann.look('same', parse_json(look + '{"x":9,"y":7}}')!)!
	team.now += 99
	compare_viewers(ann, wants[2])!
	ann.look('same', no_cursor)!
	team.now++
	compare_viewers(ann, wants[3])!
	assert field(ben.here()!.viewers[0].as_map(), 'since').i64() == 1000
	compare_viewers(linked, wants[0])!
	ann.leave('same')!
	compare_viewers(ann, wants[4])!
	ben.leave('same')!
	compare_viewers(ann, wants[5])!
	ann.look('again', no_cursor)!
	compare_viewers(ben, wants[6])!
	linked.look('again', no_cursor)!
	assert field(linked.here()!.viewers[0].as_map(), 'cursor') is json2.Null
	if _ := ann.look('alias', parse_json(look + 'null,"name":"Ben"}')!) {
		assert false
	}
	if _ := ann.look('../', point) {
		assert false
	}
	duplicate := h.hold(s, s.room, false)!
	if _ := duplicate.look('again', point) {
		assert false
	}
	duplicate.release()
	assert h.stats().viewers == 2
	assert ann.motion(parse_json('{"kind":"cursor","x":9,"y":2}')!)!
	assert ben.poll(0)!.events.len == 1 && linked.poll(0)!.events.len == 0
	team.gen++
	compare_viewers(ben, wants[0])!
	ann.look('again', no_cursor)!
	assert field(ben.here()!.viewers[0].as_map(), 'cursor') is json2.Null
	agent := h.hold(Scope{ ...s, kind: 'agent', session: rand.uuid_v4() }, s.room, false)!
	agent.look('agent', no_cursor)!
	assert str_field(ann.here()!.viewers[1].as_map(), 'name') == ''
	agent.release()
	ann.release()
	compare_viewers(ben, wants[0])!
	h.reload()!
	assert h.stats().viewers == 0 && ben.poll(0)!.events.len == 0
	team.now--
	if _ := ben.here() {
		assert false
	}
	h.close()
	if _ := ben.items() {
		assert false
	}
	if _ := linked.here() {
		assert false
	}
}

fn test_pi_board_messages() ! {
	samples := field(reference_host()!, 'samples').as_array()
	assert samples.len == 69
	english := messages(map[string]string{})!
	mut translations := map[string]string{}
	for sample in samples {
		m := sample.as_map()
		key := str_field(m, 'key')
		translations[key] = 'xx ' + key
		assert english.label(key, '1')! == str_field(m, 'one')
		value := if key in ['you', 'follow', 'stopFollowing', 'following'] {
			'Anna'
		} else {
			'12345'
		}
		assert english.label(key, value)! == str_field(m, 'more')
	}
	translated := messages(translations)!
	for sample in samples {
		m := sample.as_map()
		assert translated.label(str_field(m, 'key'), '1')! == str_field(m, 'translated')
	}
	if _ := messages({
		'unexpected': 'translate'
	}) {
		assert false
	}
	if _ := english.label('sentItems', '-1') {
		assert false
	}
}
