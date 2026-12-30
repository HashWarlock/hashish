module roomboard

import compress.zlib
import crypto.sha256
import encoding.base64
import encoding.binary
import hashish.internal.model { digest, encode, field, parse_json, sha, str_field, valid_uuid }
import json2
import os
import rand
import time

struct WorkerLab {
	root  string
	actor Agent
mut:
	boards    map[string]Destination
	titles    map[string]string
	roles     map[string]string
	ms        i64 = 1000
	epoch     i64 = 1
	stop      bool
	behavior  string
	sleeps    []int
	denied    bool
	makes     int
	misdirect string
}

fn board_lab() !&WorkerLab {
	root := os.join_path(os.temp_dir(), 'pi-worker-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return &WorkerLab{ root: root, actor: Agent{'billing', sha('synthetic'), rand.uuid_v4()} }
}

fn (lab &WorkerLab) close() {
	for _, board in lab.boards { board.host.close() }
	os.rmdir_all(lab.root) or {}
}

fn (mut lab WorkerLab) serve() !Worker {
	return worker(lab.root, lab.actor, WorkerHost{
		locate:  fn [mut lab] (actor Agent, board string) !Destination {
			assert actor == lab.actor
			id := if lab.misdirect != '' { lab.misdirect } else { board }
			return lab.boards[id] or { return error('Private registry detail') }
		}
		reserve: fn [mut lab] (actor Agent, at string, title string) !Destination {
			assert actor == lab.actor
			if at != lab.actor.session { return error('No permission at workspace') }
			lab.makes++
			id := rand.uuid_v4()
			sc := Scope{ product: actor.product, room: at, board: id, principal: actor.principal, kind: 'agent', session: actor.session }
			service := host(lab.root, sc, fn [mut lab] (scope Scope, _ string) Authority {
				role := if scope.kind == 'person' {
					'admin'
				} else {
					lab.roles[scope.board] or { 'editor' }
				}
				return Authority{ kind: kind_name, role: role, generation: lab.epoch, visible: !lab.denied, display_name: 'Ann' }
			}, fn [mut lab] () i64 { return lab.ms })!
			target := Destination{service, at, at, id}
			lab.boards[id] = target
			lab.titles[title] = id
			return target
		}
		stopped: fn [mut lab] () bool { return lab.stop }
		pause:   fn [mut lab] (delay int) ! {
			lab.sleeps << delay
			lab.ms += delay
			match lab.behavior {
				'cancel' { lab.stop = true }
				'rotate' { lab.epoch++ }
				'denied' { lab.denied = true }
				'decoration' { return error('Pointer lost') }
				else {}
			}
		}
	})!
}

fn (lab &WorkerLab) observer(id string, look bool) !Hold {
	target := lab.boards[id] or { return error(invalid) }
	who := Scope{ product: lab.actor.product, room: target.home, board: id, kind: 'person', principal: sha('observer') }
	held := target.host.hold(who, target.workspace, false)!
	if look {
		held.look('watching', parse_json('{"viewport":{"x":0,"y":0,"w":800,"h":600},"cursor":null}')!)!
	}
	return held
}

fn worker_board(w Worker, title string) !string {
	response := w.call(worker_names[0], {
		'name': json2.Any(title)
	})!
	return str_field(response.structured_output.as_map(), 'board')
}

fn image_summary(block json2.Any) !json2.Any {
	m := block.as_map()
	assert str_field(m, 'type') == 'image'
	bytes := base64.decode(str_field(m, 'data'))
	assert bytes.len >= 57 && bytes[1..4].bytestr() == 'PNG'
	assert bytes[37..41].bytestr() == 'IDAT'
	n := int(binary.big_endian_u32_at(bytes, 33))
	rows := zlib.decompress(bytes[41..41 + n])!
	return {
		'mimeType': field(m, 'mimeType')
		'width':    binary.big_endian_u32_at(bytes, 16)
		'height':   binary.big_endian_u32_at(bytes, 20)
		'rows':     sha256.sum(rows).hex()
	}
}

fn check_worker_record(got json2.Any, want json2.Any, mapping map[string]string, session string) {
	mut row := got.as_map().clone()
	expect := want.as_map()
	alias := str_field(expect, 'id')
	assert str_field(row, 'id') == mapping[alias]
	row['id'] = alias
	by := field(row, 'by').as_map()
	assert str_field(by, 'session') == session && str_field(by, 'kind') == 'agent'
	row['by'] = {
		'kind':    json2.Any('agent')
		'session': 'session'
	}
	assert digest(json2.Any(row)) == digest(want), encode(json2.Any(row))
}

fn check_worker_page(result Answer, rec map[string]json2.Any, mapping map[string]string, session string) ! {
	mut output := result.structured_output.as_map().clone()
	if 'image' in rec {
		assert result.output.len == 2
		assert digest(image_summary(result.output[0])!) == digest(field(rec, 'image'))
		assert str_field(field(output, 'image').as_map(), 'data') == str_field(result.output[0].as_map(), 'data')
		output.delete('image')
	}
	rows := field(output, 'items').as_array()
	order := field(rec, 'order').as_array()
	assert rows.len == order.len, 'page ${rows.len} expected ${order.len}'
	for i, item in rows {
		assert str_field(item.as_map(), 'id') == mapping[order[i].str()]
	}
	if 'items' in rec {
		for i, want in field(rec, 'items').as_array() {
			check_worker_record(rows[i], want, mapping, session)
		}
	} else {
		edges := field(rec, 'edges').as_array()
		check_worker_record(rows.first(), edges[0], mapping, session)
		check_worker_record(rows.last(), edges[1], mapping, session)
	}
	output.delete('items')
	assert digest(json2.Any(output)) == digest(field(rec, 'page')), encode(json2.Any(output))
}

fn compare_mentions(w Worker, records []json2.Any, mapping map[string]string) ! {
	assert records.len == 3
	for record in records {
		r := record.as_map()
		budget := field(r, 'budget').as_map()
		value := w.mention(mapping[str_field(r, 'board')], field(budget, 'bytes').i64(), field(budget, 'images').int())!
		out := value.as_map()
		assert str_field(out, 'kind') == 'expanded'
		assert str_field(out, 'cut') == str_field(r, 'cut')
		parts := field(out, 'content').as_array()
		wants := field(r, 'content').as_array()
		assert parts.len == wants.len
		if parts.len == 2 {
			assert digest(image_summary(parts.first())!) == digest(wants.first())
		}
		text := parse_json(str_field(parts.last().as_map(), 'text'))!.as_map()
		want := wants.last().as_map()
		assert digest(field(text, 'region')) == digest(field(want, 'region'))
		rows := field(text, 'items').as_array()
		assert rows.len == field(want, 'items').as_array().len
		for i, row in rows {
			check_worker_record(row, field(want, 'items').as_array()[i], mapping, w.actor.session)
		}
	}
}

fn check_walk(s Hold, want json2.Any, mapping map[string]string, session string) ! {
	got := s.poll(0)!.events
	expected := field(want.as_map(), 'events').as_array()
	assert got.len == expected.len
	for i, event in got {
		d := event.as_map()
		ref := expected[i].as_array()
		by := field(d, 'who').as_map()
		assert str_field(by, 'kind') == 'agent' && str_field(by, 'session') == session
		kind := str_field(d, 'kind')
		assert kind == ref[0].str()
		if kind == 'cursor' {
			assert field(d, 'x').f64() == ref[1].f64() && field(d, 'y').f64() == ref[2].f64()
		} else {
			id := if kind == 'shape' {
				str_field(field(d, 'item').as_map(), 'id')
			} else {
				str_field(d, 'item')
			}
			assert id == mapping[ref[1].str()]
			if kind == 'stroke' {
				assert digest(field(d, 'points')) == digest(ref[2])
			}
		}
	}
}

fn worker_inputs(raw json2.Any, verb string, mapping map[string]string) !json2.Any {
	mut d := raw.as_map().clone()
	if 'board' in d { d['board'] = mapping[str_field(d, 'board')] or { return error(invalid) } }
	if 'batch' in d {
		mut items := []json2.Any{}
		for x in 0 .. field(d, 'count').int() {
			mut item := {
				'kind': json2.Any('text')
				'x':    x
				'y':    0
				'text': 'note ' + x.str()
			}
			if str_field(d, 'batch') == 'unicode' {
				item['text'] = 'é🌎'.repeat(360)
				item['size'] = 4
				item['width'] = 40
			}
			items << json2.Any(item)
		}
		d.delete('batch')
		d.delete('count')
		d['items'] = items
	} else if verb in ['change', 'erase'] {
		mut items := []json2.Any{}
		for v in field(d, 'items').as_array() {
			if verb == 'erase' {
				items << json2.Any(mapping[v.str()])
				continue
			}
			mut patch := v.as_map().clone()
			patch['item'] = mapping[str_field(patch, 'item')]
			items << json2.Any(patch)
		}
		d['items'] = items
	}
	return d
}

fn test_original_worker_calls() ! {
	source := parse_json($embed_file('@VMODROOT/hashish/internal/roomboard/testdata/pi-board-worker.json').to_string())!.as_map()
	assert str_field(source, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert field(source, 'cases').as_array().len == 10
	desc := field(source, 'descriptions').as_array()
	assert desc.len == 6
	for i, tool in desc {
		assert str_field(tool.as_map(), 'name') == worker_names[i]
	}
	mut lab := board_lab()!
	defer { lab.close() }
	worker_api := lab.serve()!
	mut mapping := map[string]string{}
	mut active := map[string]Hold{}
	calls := field(source, 'calls').as_array()
	assert calls.len == 39
	for index, row in calls {
		rec := row.as_map()
		verb := str_field(rec, 'verb')
		args := field(rec, 'args')
		if str_field(rec, 'error') == 'viewer' {
			view_id := worker_board(worker_api, 'Theirs')!
			mapping[str_field(args.as_map(), 'board')] = view_id
			lab.roles[view_id] = 'viewer'
		}
		input := worker_inputs(args, verb, mapping)!
		name := 'pi__canvas__board__' + verb
		result := worker_api.call(name, input) or {
			match str_field(rec, 'error') {
				'viewer' {
					assert err.msg().contains('you may read ') && err.msg().contains('ask_elevation')
				}
				'notText' {
					assert err.msg().contains('is no text')
				}
				else { return error('call ${index} ${verb} failed ${err.msg()}') }
			}
			continue
		}
		assert 'error' !in rec
		assert result.replay_safe == field(desc[worker_names.index(name)].as_map(), 'safe').bool()
		mut out := result.structured_output.as_map().clone()
		out.delete('image')
		assert encode(json2.Any(out)) == str_field(result.output.last().as_map(), 'text')
		bid := str_field(result.subject.as_map(), 'board')
		if verb == 'make' {
			assert valid_uuid(bid) && bid == str_field(out, 'board')
			mapping[str_field(rec, 'board')] = bid
			title := str_field(args.as_map(), 'name')
			assert lab.titles[title] == bid && bid !in lab.roles
			if title in ['Watched', 'Unwatched'] {
				active[bid] = lab.observer(bid, title == 'Watched')!
			}
		} else {
			assert bid == str_field(input.as_map(), 'board')
			if verb in ['view', 'read'] {
				check_worker_page(result, rec, mapping, lab.actor.session)!
			} else {
				wanted := field(rec, 'ids').as_array()
				ids := field(out, 'items').as_array()
				assert ids.len == wanted.len
				for i, id in ids {
					key := wanted[i].str()
					if verb == 'draw' {
						assert key !in mapping && valid_uuid(id.str()) && id.str() !in mapping.values()
						mapping[key] = id.str()
					} else {
						assert mapping[key] == id.str()
					}
				}
			}
		}
		if index == 33 {
			compare_mentions(worker_api, field(source, 'mentions').as_array(), mapping)!
		}
	}
	for movement in field(source, 'motion').as_array() {
		bid := lab.titles[str_field(movement.as_map(), 'title')]
		s := active[bid] or { return error(invalid) }
		check_walk(s, movement, mapping, lab.actor.session)!
		s.release()
	}
	assert lab.sleeps == [120, 120]
	for _, dest in lab.boards {
		assert dest.host.stats().holders == 0 && dest.host.stats().viewers == 0
	}
}

fn new_shapes(board string, count int) !json2.Any {
	mut values := []json2.Any{}
	for i in 0 .. count {
		values << json2.Any({
			'kind': json2.Any('rect')
			'x':    i
			'y':    i
			'w':    10
			'h':    10
		})
	}
	return {
		'board': json2.Any(board)
		'items': values
	}
}

fn test_worker_stop_rollbacks_and_walk_limits() ! {
	for behavior in ['cancel', 'rotate', 'denied', 'decoration', 'normal'] {
		mut lab := board_lab()!
		defer { lab.close() }
		w := lab.serve()!
		id := worker_board(w, 'Plan')!
		person := lab.observer(id, true)!
		lab.behavior = behavior
		if behavior in ['cancel', 'rotate', 'denied'] {
			if _ := w.call(worker_names[3], new_shapes(id, 21)!) {
				assert false
			}
			lab.denied = false
			lab.stop = false
			assert person.items()!.revision == 0 && person.items()!.items.len == 0
			if behavior == 'cancel' {
				events := person.poll(0)!.events
				assert events.len == 22
				for event in events[2..] {
					assert str_field(event.as_map(), 'kind') == 'cancel'
				}
			}
		} else {
			result := w.call(worker_names[3], new_shapes(id, 21)!)!
			assert field(result.structured_output.as_map(), 'items').as_array().len == 21
			assert person.items()!.revision == 1 && person.items()!.items.len == 21
		}
		if behavior == 'normal' {
			assert lab.sleeps.len == 20 && lab.sleeps.all(it == 100)
			assert lab.ms == 3000 && person.poll(0)!.events.len == 60
		} else {
			assert lab.sleeps == [100]
		}
		assert person.here()!.viewers.all(str_field(field(it.as_map(), 'by').as_map(), 'kind') == 'person')
		assert person.host.stats().holders == 1
		person.release()
	}
}

fn test_worker_refuses_cross_scope_forgery_and_hidden_references() ! {
	mut lab := board_lab()!
	defer { lab.close() }
	w := lab.serve()!
	a := worker_board(w, 'One')!
	b := worker_board(w, 'Two')!
	before := lab.makes
	for payload in ['{"name":"bad","role":"admin"}', '{"name":"bad","workspace":"../"}', '{"name":""}',
		'{"name":"bad","session":"injected"}'] {
		if _ := w.call(worker_names[0], parse_json(payload)!) {
			assert false
		}
	}
	assert lab.makes == before
	lab.misdirect = b
	if _ := w.call(worker_names[3], new_shapes(a, 1)!) {
		assert false
	}
	assert str_field(w.mention(a, 100, 0)!.as_map(), 'kind') == 'unavailable'
	lab.misdirect = ''
	second := lab.observer(b, false)!
	defer { second.release() }
	assert second.items()!.items.len == 0
	mut args := {
		'board': json2.Any(a)
	}
	for name in ['make', 'read', 'pi__canvas__board__retire', 'pi__canvas__board__clear',
		'pi__canvas__board__send'] {
		if _ := w.call(name, args) {
			assert false
		}
	}
	for invalid_after in [json2.Any(0.25), json2.Any('1'), json2.Any(true),
		json2.Any(i64(9007199254740992))] {
		args['after'] = invalid_after
		if _ := w.call(worker_names[2], args) {
			assert false
		}
	}
	args.delete('after')
	args['principal'] = lab.actor.principal
	if _ := w.call(worker_names[2], args) {
		assert false
	}
	args.delete('principal')
	if _ := w.call(worker_names[3], new_shapes(a, 501)!) {
		assert false
	}
	if _ := w.call(worker_names[3], new_shapes(a, 0)!) {
		assert false
	}
	if _ := w.mention(a, -1, 0) {
		assert false
	}
	if _ := w.mention(a, 1, -1) {
		assert false
	}
	lab.denied = true
	secret := w.mention(a, 1000, 1)!
	missing := w.mention(rand.uuid_v4(), 1000, 1)!
	assert digest(secret) == digest(missing) && secret.as_map().len == 1
	if _ := w.call(worker_names[2], args) {
		assert false
	} else {
		assert err.msg() == unavailable
	}
	lab.denied = false
	lab.stop = true
	if _ := w.call(worker_names[0], {
		'name': json2.Any('Stopped')
	}) {
		assert false
	}
	assert lab.makes == before
	assert str_field(w.mention(b, 1000, 0)!.as_map(), 'kind') == 'unavailable'
}

fn worker_elapsed(name string, samples []i64) {
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.Any({
		'operation': json2.Any(name)
		'ns':        samples.map(json2.Any(it))
		'p50':       sorted[49]
		'p95':       sorted[94]
		'p99':       sorted[98]
	}).json_str())
}

fn test_worker_measurements() ! {
	if os.getenv('HASHISH_BOARD_WORKER_BENCH') != '1' { return }
	mut lab := board_lab()!
	defer { lab.close() }
	w := lab.serve()!
	id := worker_board(w, 'Metrics')!
	w.call(worker_names[3], new_shapes(id, 500)!)!
	mut reads := []i64{}
	mut mentions := []i64{}
	args := json2.Any({
		'board': json2.Any(id)
	})
	for i in 0 .. 110 {
		mut clock := time.new_stopwatch()
		page := w.call(worker_names[2], args)!
		reading := clock.elapsed().nanoseconds()
		assert field(page.structured_output.as_map(), 'more').int() > 0
		clock.restart()
		ref := w.mention(id, 4096, 0)!
		expansion := clock.elapsed().nanoseconds()
		assert 'cut' in ref.as_map()
		if i >= 10 {
			reads << reading
			mentions << expansion
		}
	}
	worker_elapsed('read', reads)
	worker_elapsed('mention', mentions)
}
