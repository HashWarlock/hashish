module roomboard

import hashish.internal.model { digest, field, parse_json, sha, str_field }
import json2
import os
import rand

struct Clock {
mut:
	ms i64 = 1000
}

struct Access {
mut:
	draw bool = true
	read bool = true
	gen  i64  = 1
}

fn (mut a Access) connect(root string, s Scope, create bool) !Board {
	return open(root, s, create, fn [mut a] (_ Scope) Grant {
		return Grant{ generation: a.gen, draw: a.draw, read: a.read, make: a.draw, retire: a.draw }
	})!
}

fn test_pi_live_draft_and_budget() ! {
	data := parse_json($embed_file('@VMODROOT/hashish/internal/roomboard/testdata/pi-board-drawing.json').to_string())!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	events := field(data, 'motion').as_array()
	rates := field(data, 'rates').as_array()
	assert events.len == 5 && rates.len == 7
	root := os.join_path(os.temp_dir(), 'board-relay-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut access := &Access{}
	mut other := &Access{}
	mut clock := &Clock{}
	s := Scope{ product: 'sales', room: rand.uuid_v4(), board: rand.uuid_v4(), principal: sha('a'), kind: 'person' }
	writer := access.connect(root, s, true)!
	defer { writer.close() }
	observer := other.connect(root, Scope{ ...s, principal: sha('b') }, false)!
	defer { observer.close() }
	reopened := access.connect(root, s, false)!
	defer { reopened.close() }
	get_ms := fn [mut clock] () i64 { return clock.ms }
	mut relay := writer.relay(get_ms)!
	mut pos := i64(0)
	for e in events {
		step := e.as_map()
		if field(step, 'reset').bool() {
			relay = writer.relay(get_ms)!
			pos = 0
		}
		assert relay.send(writer, field(step, 'event'))!
		page := relay.poll(observer, pos)!
		assert page.through == pos + 1 && !page.missed && page.events.len == 1
		assert page.drafts.len == 1
		view := page.drafts[0].as_map()
		for key in ['strokes', 'shapes', 'cursor'] {
			assert digest(field(view, key)) == digest(field(step, key)), key + field(view, key).str()
		}
		assert str_field(field(view, 'who').as_map(), 'person') == s.principal
		pos = page.through
		assert relay.poll(observer, pos)!.events.len == 0
	}
	relay = writer.relay(get_ms)!
	mut sent := 0
	for step in rates {
		record := step.as_map()
		clock.ms = field(record, 'ms').i64()
		kind := str_field(record, 'kind')
		event := match kind {
			'cursor' {
				json2.Any({
					'kind': json2.Any('cursor')
					'x':    1
					'y':    3
				})
			}
			'stroke' { field(events[0].as_map(), 'event') }
			'shape' { field(events[3].as_map(), 'event') }
			else {
				json2.Any({
					'kind': json2.Any(kind)
					'item': 's'
				})
			}
		}
		mut n := 0
		for i in 0 .. field(record, 'n').int() {
			client := if str_field(record, 'user') == 'b' {
				observer
			} else if sent >= 60 {
				reopened
			} else {
				writer
			}
			if relay.send(client, event)! {
				n++
				sent++
			}
		}
		assert n == field(record, 'sent').int()
	}
	assert sent == 64
	page := relay.poll(observer, 0)!
	assert page.through == sent && page.events.len == sent && page.drafts.len == 2
	// Dropping a sender's grant removes both their draft and the pending events.
	access.draw = false
	access.read = false
	assert relay.poll(observer, 0)!.events.len == 1
	access.read = true
	access.gen++
	assert relay.poll(observer, 0)!.events.len == 1
	clock.ms += 10001
	expired := relay.poll(observer, 0)!
	assert expired.missed && expired.events.len == 0 && expired.drafts.len == 0
	assert observer.read(Read{})!.revision == 0
}

fn test_motion_requires_live_scoped_permissions_and_valid_payloads() ! {
	root := os.join_path(os.temp_dir(), 'board-private-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut owner := &Access{}
	mut reader := &Access{ draw: false }
	s := Scope{ product: 'sales', room: rand.uuid_v4(), board: rand.uuid_v4(), principal: sha('admin'), kind: 'person' }
	admin := owner.connect(root, s, true)!
	defer { admin.close() }
	guest := reader.connect(root, Scope{ ...s, principal: sha('viewer') }, false)!
	defer { guest.close() }
	other := owner.connect(root, Scope{ ...s, room: rand.uuid_v4() }, true)!
	defer { other.close() }
	mut clock := &Clock{}
	relay := admin.relay(fn [mut clock] () i64 { return clock.ms })!
	point := parse_json('{"kind":"cursor","x":1,"y":2}')!
	transform := parse_json('{"kind":"transform","placements":[{"item":"s","x":1,"y":2,"w":3,"h":4,"rotation":0}]}')!
	assert relay.send(guest, point)!
	if _ := relay.send(guest, transform) {
		assert false
	}
	if _ := relay.poll(other, 0) {
		assert false
	}
	if _ := relay.send(other, point) {
		assert false
	}
	assert relay.send(admin, transform)!
	moved := relay.poll(guest, 1)!
	assert moved.events.len == 1 && moved.drafts.len == 1
	assert str_field(moved.events[0].as_map(), 'kind') == 'transform'
	for bad in [
		'{"kind":"cursor","x":1,"y":2,"who":{"kind":"server"}}',
		'{"kind":"cursor","x":-1000001,"y":2}',
		'{"kind":"shape","item":{}}',
		'{"kind":"transform","placements":[]}',
		'{"kind":"stroke","item":"s","points":[0],"style":{"color":"ink","fill":"none","stroke":"thin"}}',
		'{"kind":"end","item":""}',
	] {
		if _ := relay.send(admin, parse_json(bad)!) {
			assert false
		}
	}
	if _ := relay.poll(guest, 3) {
		assert false
	}
	clock.ms = 999
	if _ := relay.send(guest, point) {
		assert false
	}
	clock.ms = 1001
	reader.read = false
	if _ := relay.send(guest, point) {
		assert false
	}
	if _ := relay.poll(guest, 0) {
		assert false
	}
	assert relay.poll(admin, 0)!.events.len == 1
	reader.read = true
	reader.gen++
	for i in 0 .. 520 {
		clock.ms += 17
		assert relay.send(admin, point)!
	}
	lost := relay.poll(guest, 1)!
	assert lost.missed && lost.events.len == 512 && lost.through == 522
	assert admin.read(Read{})!.items.len == 0
	admin.edit('retire', [], 0)!
	if _ := relay.poll(guest, 1) {
		assert false
	}
	if _ := relay.send(guest, point) {
		assert false
	}
}
