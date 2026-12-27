module roomtelemetry

import hashish.internal.model { encode, field, parse_json, render, str_field }
import json2
import os
import time

const sample_id = '00000000-0000-4000-8000-000000000001'

fn sample(role string) Binding {
	return Binding{
		role:        role
		incarnation: sample_id
		principal:   'sha256:' + '4'.repeat(64)
		worker_host: if role == 'worker' { 'billing|jobs' } else { '' }
		authorize:   fn [role] (action string, subject string) bool {
			return action.starts_with('telemetry.' + role + '.') && subject == 'sha256:' + '4'.repeat(64)
		}
	}
}

fn reference() ![]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/roomtelemetry/testdata/pi-telemetry-link.json').to_string()
	result := parse_json(raw)!.as_map()
	assert str_field(result, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert str_field(result, 'sample') == sample_id
	return field(result, 'cases').as_array()
}

fn sample_payload(frame json2.Any) json2.Any {
	return frame.as_array()[4].as_array()[1]
}

fn check_frame(data []u8, frame json2.Any) ! {
	assert render(parse_json(data.bytestr())!, .canonical) == render(frame, .canonical)
}

fn connect(client Sender, server Collector, frames []json2.Any) !(i64, i64) {
	c := client.connect()!
	s := server.connect()!
	// The local transport advertises a narrower call window. Exercise
	// the pinned greetings as well as both local greetings.
	assert tuple(c.data)![2].str() == sample_id
	assert tuple(s.data)![1].int() == 5
	assert server.receive(s.epoch, encode(frames[1]).bytes(), 0)!.len == 0
	hold := client.receive(c.epoch, encode(frames[0]).bytes())!
	check_frame(hold, frames[2])!
	bound := server.receive(s.epoch, hold, 0)!
	check_frame(bound, frames[3])!
	ack := client.receive(c.epoch, bound)!
	check_frame(ack, frames[4])!
	assert server.receive(s.epoch, ack, 0)!.len == 0
	assert client.stats().live
	return c.epoch, s.epoch
}

fn compare_depths(client Sender, server Collector, counts json2.Any) {
	row := counts.as_array()
	assert client.stats().recorder.queued_spans == row[0].int()
	assert server.state.recorder.stats().queued_spans == row[1].int()
}

fn test_page_and_worker_replay_the_pinned_host_transcripts() ! {
	cases := reference()!
	assert cases.len == 2
	for raw in cases {
		item := raw.as_map()
		frames := field(item, 'frames').as_array()
		assert frames.len == 17
		history := field(item, 'history').as_array()
		b := sample(str_field(item, 'role'))
		client := new_sender(b)!
		server := new_collector(b)!
		assert client.record(sample_payload(frames[5]))! == 1
		client.schedule(true)!
		assert client.dispatch(1)!.kind == 'requeued'
		compare_depths(client, server, history[0])
		ce, se := connect(client, server, frames)!
		client.schedule(true)!
		first := client.dispatch(1)!
		check_frame(first.data, frames[5])!
		reply := server.receive(se, first.data, 1)!
		check_frame(reply, frames[6])!
		assert client.receive(ce, reply)!.len == 0
		compare_depths(client, server, history[1])
		assert client.record(sample_payload(frames[7]))! == 1
		client.schedule(true)!
		second := client.dispatch(2)!
		check_frame(second.data, frames[7])!
		lost := server.receive(se, second.data, 2)!
		check_frame(lost, frames[8])!
		server.disconnect(se)
		client.disconnect(ce)
		client.disconnect(ce)
		compare_depths(client, server, history[2])
		assert client.record(sample_payload(frames[14]))! == 1
		client.schedule(true)!
		assert client.dispatch(3)!.kind == 'requeued'
		compare_depths(client, server, history[3])
		nc, ns := connect(client, server, frames[9..])!
		client.schedule(true)!
		next := client.dispatch(3)!
		check_frame(next.data, frames[14])!
		assert nc > ce && ns > se && next.epoch == nc
		client.disconnect(ce)
		server.disconnect(se)
		if _ := client.receive(ce, reply) {
			assert false
		}
		if _ := client.receive(ce, lost) {
			assert false
		}
		if _ := server.receive(se, next.data, 3) {
			assert false
		}
		assert client.stats().sender.sending
		last := server.receive(ns, next.data, 3)!
		check_frame(last, frames[15])!
		assert client.receive(nc, last)!.len == 0
		compare_depths(client, server, history[4])
		totals := client.stats()
		assert totals.written == 2 && totals.dropped == 0
		assert totals.sender.delivered == 2 && totals.sender.refused == 1
		assert totals.sender.requeued == 2 && totals.sender.rejected == 0
		release := client.close()
		check_frame(release.data, frames[16])!
		assert server.receive(ns, release.data, 4)!.len == 0
		assert render(server.take(4, true)!, .canonical) == render(field(item, 'stored'), .canonical)
		assert span_count(server.take(4, true)!) == 0
		server.close()
		if _ := client.connect() {
			assert false
		}
		if _ := server.connect() {
			assert false
		}
	}
}

struct Grant {
mut:
	denied string
}

fn test_host_identity_and_revocation_are_independent_of_the_wire() ! {
	page := sample('page')
	for invalid in [
		Binding{ ...page, principal: 'sha256:' + '5'.repeat(64) },
		Binding{ ...page, incarnation: 'not-a-uuid' },
		Binding{ ...page, worker_host: 'jobs' },
		Binding{ ...page, role: 'worker' },
		Binding{ ...page, role: 'admin' },
		Binding{ ...page, capacity: 0 },
		Binding{ ...page, capacity: 4097 },
	] {
		if _ := new_collector(invalid) {
			assert false
		}
		if _ := new_sender(invalid) {
			assert false
		}
	}
	for raw in reference()! {
		item := raw.as_map()
		frames := field(item, 'frames').as_array()
		original := sample(str_field(item, 'role'))
		mut access := &Grant{}
		b := Binding{
			...original
			authorize: fn [access] (action string, principal string) bool {
				return !action.ends_with('.' + access.denied)
			}
		}
		client := new_sender(b)!
		server := new_collector(b)!
		access.denied = 'bind'
		if _ := client.connect() {
			assert false
		}
		if _ := server.connect() {
			assert false
		}
		access.denied = ''
		bad := server.connect()!
		if _ := server.receive(bad.epoch, encode(frames[0]).bytes(), 0) {
			assert false
		}
		wrong := server.connect()!
		server.receive(wrong.epoch, encode(frames[1]).bytes(), 0)!
		other := sample(if b.role == 'page' { 'worker' } else { 'page' })
		if _ := server.receive(wrong.epoch, wire(other.hold())!, 0) {
			assert false
		}
		mismatch := client.connect()!
		client.receive(mismatch.epoch, encode(frames[0]).bytes())!
		if _ := client.receive(mismatch.epoch, wire(other.bound())!) {
			assert false
		}
		ce, se := connect(client, server, frames)!
		assert client.record(sample_payload(frames[5]))! == 1
		client.schedule(true)!
		packet := client.dispatch(1)!
		access.denied = 'collect'
		if _ := server.receive(se, packet.data, 1) {
			assert false
		}
		client.disconnect(ce)
		assert span_count(server.take(1, true)!) == 0
		access.denied = ''
		_, next := connect(client, server, frames)!
		assert client.record(sample_payload(frames[5]))! == 1
		client.schedule(true)!
		issued := client.dispatch(2)!
		reply := server.receive(next, issued.data, 2)!
		access.denied = 'send'
		if _ := client.receive(issued.epoch, reply) {
			assert false
		}
		assert client.stats().sender.refused == 2 && !client.stats().live
		if _ := client.record(sample_payload(frames[5])) {
			assert false
		}
		access.denied = 'read'
		if _ := server.take(2, true) {
			assert false
		}
		access.denied = ''
		assert span_count(server.take(2, true)!) == 1
		server.disconnect(next)
		_, last := connect(client, server, frames)!
		client.record(sample_payload(frames[5]))!
		client.schedule(true)!
		access.denied = 'bind'
		assert client.dispatch(3)!.kind == 'requeued'
		assert !client.stats().live
		if _ := server.receive(last, encode(frames[5]).bytes(), 3) {
			assert false
		}
		assert span_count(server.take(3, true)!) == 0
		client.close()
		server.close()
	}
}

fn test_invalid_payloads_and_receipts_fail_closed() ! {
	frames := field(reference()![0].as_map(), 'frames').as_array()
	page := sample('page')
	incoming := encode(frames[5])
	unsafe_call := incoming.replace('"ok":true', '"token":"synthetic"')
	assert incoming != unsafe_call
	client := new_sender(page)!
	server := new_collector(page)!
	if _ := client.record(sample_payload(parse_json(unsafe_call)!)) {
		assert false
	}
	if _ := client.record(sample_payload(field(reference()![1].as_map(), 'frames').as_array()[5])) {
		assert false
	}
	for invalid in [unsafe_call, '["c",0,0,1,[0,{"spans":[]}]]', '["c",0,1,0,[0,{"spans":[]}]]',
		'["c",1,0,0,[0,{"spans":[]}]]', '["c",0,0,0,[0,{"spans":[],"spans":[]}]]',
		'["c",0,0,0,[0,{"spans":[]}],null,{"pi-sqlite-span":"injected"}]',
		'["@",1,["c",0,0,0,[0,{"spans":[]}]]]', '["a"]', '[]', '[false]'] {
		ce, se := connect(client, server, frames)!
		if _ := server.receive(se, invalid.bytes(), 0) {
			assert false
		} else {
			assert err.msg() == unavailable
		}
		if _ := server.receive(se, incoming.bytes(), 0) {
			assert false
		}
		client.disconnect(ce)
	}
	assert span_count(server.take(1, true)!) == 0
	for i, invalid in ['["r",1,[0,{"written":1,"dropped":0}]]', '["r",0,[0,{"written":1,"dropped":1}]]',
		'["r",0,[0,{"written":0,"dropped":0}]]', '["r",0,[0,{"written":2,"dropped":-1}]]',
		'["r",0,[0,{"written":0.5,"dropped":0.5}]]', '["r",0,[0,{"written":1,"dropped":0,"attr":1}]]'] {
		ce, se := connect(client, server, frames)!
		client.record(sample_payload(frames[5]))!
		client.schedule(true)!
		assert client.dispatch(2)!.kind == 'deliver'
		if _ := client.receive(ce, invalid.bytes()) {
			assert false
		} else {
			assert err.msg() == unavailable
		}
		client.disconnect(ce)
		assert client.stats().sender.refused == u64(i + 1)
		server.disconnect(se)
	}
	assert client.stats().written == 0 && client.stats().sender.delivered == 0
	client.close()
	server.close()
}

fn test_fifo_refusal_replay_and_graceful_close() ! {
	frames := field(reference()![0].as_map(), 'frames').as_array()
	b := sample('page')
	client := new_sender(b)!
	server := new_collector(b)!
	ce, se := connect(client, server, frames)!
	assert client.receive(ce, '["p"]'.bytes())!.bytestr() == '["P"]'
	assert server.receive(se, '["p"]'.bytes(), 0)!.bytestr() == '["P"]'
	client.record(sample_payload(frames[5]))!
	client.schedule(true)!
	first := client.dispatch(1)!
	client.record(sample_payload(frames[7]))!
	client.schedule(true)!
	assert client.dispatch(2)!.kind == 'busy'
	client.receive(ce, '["e",0,{"kind":"chord","error":"refused"}]'.bytes())!
	assert client.stats().sender.refused == 1
	next := client.dispatch(3)!
	check_frame(next.data, frames[7])!
	client.receive(ce, encode(frames[8]).bytes())!
	assert client.dispatch(4)!.kind == 'idle'
	if _ := client.receive(ce, encode(frames[8]).bytes()) {
		assert false
	}
	assert client.stats().sender.delivered == 1
	server.receive(se, first.data, 1)!
	if _ := server.receive(se, first.data, 1) {
		assert false
	}
	assert span_count(server.take(1, true)!) == 1
	_, _ := connect(client, server, frames)!
	client.record(sample_payload(frames[5]))!
	client.schedule(true)!
	client.dispatch(5)!
	alias := client
	assert alias.close().kind == 'release'
	assert client.stats().sender.refused == 2
	assert client.stats().sender.stopped && !client.stats().live
	if _ := client.dispatch(6) {
		assert false
	}
	server.close()
}

fn test_budget_persists_across_reconnects_and_resets_after_a_minute() ! {
	frames := field(reference()![0].as_map(), 'frames').as_array()
	b := sample('page')
	client := new_sender(b)!
	server := new_collector(b)!
	span := field(sample_payload(frames[5]).as_map(), 'spans').as_array()[0]
	block := json2.Any({
		'spans': json2.Any([]json2.Any{len: 100, init: span})
	})
	for i in 0 .. 14 {
		ce, se := connect(client, server, frames)!
		now := if i == 13 {
			60000
		} else if i == 12 {
			59999
		} else {
			0
		}
		assert client.record(block)! == 100
		client.schedule(true)!
		packet := client.dispatch(now)!
		client.receive(ce, server.receive(se, packet.data, now)!)!
		assert span_count(server.take(now, true)!) == if i == 12 { 0 } else { 100 }
		client.disconnect(ce)
		server.disconnect(se)
	}
	assert client.stats().written == 1300 && client.stats().dropped == 100
	client.close()
	server.close()
}

fn test_telemetry_link_benchmark() ! {
	if os.getenv('HASHISH_TELEMETRY_LINK_BENCH') != '1' { return }
	b := sample('worker')
	frames := field(reference()![1].as_map(), 'frames').as_array()
	input := sample_payload(frames[5])
	mut samples := []i64{}
	for i in 0 .. 110 {
		client := new_sender(b)!
		server := new_collector(b)!
		timer := time.new_stopwatch()
		c := client.connect()!
		s := server.connect()!
		server.receive(s.epoch, c.data, 1)!
		hold := client.receive(c.epoch, s.data)!
		bound := server.receive(s.epoch, hold, 1)!
		ack := client.receive(c.epoch, bound)!
		server.receive(s.epoch, ack, 1)!
		client.record(input)!
		client.schedule(true)!
		packet := client.dispatch(1)!
		client.receive(c.epoch, server.receive(s.epoch, packet.data, 1)!)!
		server.receive(s.epoch, client.close().data, 1)!
		stored := server.take(1, true)!
		elapsed := timer.elapsed().nanoseconds()
		assert client.stats().written == 1 && span_count(stored) == 1
		assert field(stored.as_map(), 'metrics').as_array().len == 1
		server.close()
		if i >= 10 { samples << elapsed }
	}
	mut sorted := samples.clone()
	sorted.sort()
	println(encode(json2.Any({
		'warmup':  json2.Any(10)
		'samples': samples.len
		'spans':   1
		'metrics': 1
		'frames':  8
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(samples.map(json2.Any(it)))
	})))
}
