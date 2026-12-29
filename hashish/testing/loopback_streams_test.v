module testing

import encoding.hex
import hashish.internal.chord
import hashish.internal.model
import json2
import os
import time

struct StreamTrace {
	revision string
	steps    []StreamStep
}

struct StreamStep {
	action string
	tx     string
	rx     string
	pushes []string
}

struct StreamRig {
	state    chord.LiveState
	count    chord.LiveSource
	stage    chord.LiveSource
	activity EventSource
	revoked  chan bool
	stops    chan bool
	obj      TestObject
}

fn stream_rig() !StreamRig {
	state := chord.new_live_state()
	count := state.writable(1)!
	stage := state.writable('review')!
	label := state.derive([stage.signal()], fn (values []json2.Any) !json2.Any {
		if values[0].str() == 'broken' { return error('private source diagnostic') }
		return values[0]
	})!
	activity := EventSource{}
	revoked := chan bool{cap: 1}
	stops := chan bool{cap: 64}
	obj := TestObject{
		name:        'demo.product'
		version:     1
		fingerprint: '0123456789abcdef'
		admit:       fn [count, label, activity, revoked, stops] (actor Actor, params json2.Any) !ObjectBinding {
			if actor.kind != 'person' || actor.id != 'owner' || params.str() != 'billing' {
				return error(unavailable)
			}
			return ObjectBinding{
				permissions: [0]
				members:     {
					0: json2.Any('billing')
				}
				followed:    {
					1: count.signal()
					2: label
				}
				events:      {
					0: activity
				}
				methods:     [1]
				live:        fn [revoked] () bool { return revoked.len == 0 }
				invoke:      fn [count, activity] (_ int, args json2.Any) !json2.Any {
					count.set(args)!
					activity.emit(174, 'changed')!
					return json2.Any('done')
				}
				close:       fn [stops] () ! { stops <- true }
			}
		}
	}
	return StreamRig{state, count, stage, activity, revoked, stops, obj}
}

fn (rig StreamRig) site(host Host) !Loopback {
	return host.loopback(ListenerOptions{ objects: [rig.obj] })!
}

fn (rig StreamRig) bind(client LocalClient, initial []int) !ClientObject {
	return client.hold_following(rig.obj.name, 1, rig.obj.fingerprint, 'billing', initial)!
}

fn (rig StreamRig) remote(host Host) !ObjectSession {
	site := rig.site(host)!
	req := Probe{site.address, 'Bearer ' + host.token('person', 'owner')!, false, ''}
	return ObjectSession{ site: site, req: req }
}

fn stream_trace() !StreamTrace {
	trace := json2.decode[StreamTrace]($embed_file('@VMODROOT/hashish/testing/testdata/pi-object-stream.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.steps.len == 18
	return trace
}

fn test_remote_hold_against_pinned_chord_stream() ! {
	rig := stream_rig()!
	server := test_server(Options{})!
	defer { server.close() or {} }
	mut remote := rig.remote(server)!
	defer { remote.dispose() }
	mut pushes := 0
	for step in stream_trace()!.steps {
		if step.tx != '' {
			reply, advances := remote.receive(1, hex.decode(step.tx)!)!
			assert !advances && reply.hex() == step.rx
		} else {
			match step.action {
				'count' { rig.count.set(2)! }
				'failure' { rig.stage.set('broken')! }
				'event' { rig.activity.emit(173, 'saved')! }
				'healed' { rig.stage.set('ready')! }
				'ignored' { rig.count.set(3)! }
				else {
					assert false
				}
			}
		}
		frames := remote.collect()!
		assert frames.map(it.data.hex()) == step.pushes, step.action
		pushes += frames.len
	}
	assert pushes == 6 && remote.pending == 0 && remote.events.pending == 0
	assert remote.handles.len == 0 && remote.streams.len == 0 && rig.stops.len == 1
	assert rig.activity.hub.listeners.len == 0
	if os.getenv('HASHISH_TEST_STREAMS_BENCH') == '' {
		println('Matched all 18 Pi Hold steps and six pushes, including fresh starts, failure, recovery and events.')
	}
}

fn test_real_push_before_a_request_and_detached_recovery() ! {
	rig := stream_rig()!
	server := test_server(Options{})!
	defer { server.close() or {} }
	site := rig.site(server)!
	client := site.client('person', 'owner')!
	guest := site.client('person', 'guest')!
	if _ := rig.bind(guest, [1]) {
		assert false
	}
	assert guest.principal()!.id == 'guest'
	rig.activity.emit(100, 'before bind')!
	object := rig.bind(client, [1])!
	assert object.members[1]!.int() == 1 && 2 !in object.members
	// Read directly without sending another request. The server must
	// push the change during idle time on the established WebSocket.
	rig.count.set(9)!
	mut s := client.state
	frame := s.socket.read_next_message()!
	fields := chord.decode_binary(frame.payload)!.tuple
	assert fields[0].str() == 's' && s.pushed(fields)!
	assert object.updates()!.values[1]!.int() == 9
	object.follow([2, 1])!
	assert object.updates()!.values[2]!.str() == 'review'
	assert object.call(1, 10)!.str() == 'done'
	first := object.updates()!
	assert first.events.len == 1 && first.events[0].at == 174 && first.events[0].value.str() == 'changed'
	assert first.values[1]!.int() == 10 && object.updates()!.events.len == 0
	rig.stage.set('broken')!
	failed := object.updates()!
	assert failed.failed == [2] && 2 !in failed.values
	second := rig.bind(client, [2])!
	assert second.updates()!.failed == [2]
	rig.stage.set('ready')!
	assert second.updates()!.values[2]!.str() == 'ready'
	assert object.updates()!.failed.len == 0
	second.release()!
	object.follow([])!
	rig.count.set(19)!
	assert object.updates()!.values.len == 0
	object.follow([1])!
	assert object.updates()!.values[1]!.int() == 19
	object.follow([1])!
	if _ := object.follow([1, 1]) {
		assert false
	}
	if _ := object.follow([-1]) {
		assert false
	}
	assert object.updates()!.values[1]!.int() == 19
	rig.revoked <- true
	rig.activity.emit(200, 'hidden')!
	rig.count.set(20)!
	if _ := object.updates() {
		assert false
	}
	if _ := object.call(1, 21) {
		assert false
	}
	assert client.principal()!.id == 'owner'
	assert rig.stops.len == 2
	assert rig.count.signal().read()!.int() == 20
}

fn test_flow_control_release_and_rejected_fields() ! {
	rig := stream_rig()!
	server := test_server(Options{})!
	defer { server.close() or {} }
	mut remote := rig.remote(server)!
	defer { remote.dispose() }
	trace := stream_trace()!
	hello := hex.decode(trace.steps[0].tx)!
	mut delegated := chord.decode_binary(hello)!.tuple.clone()
	delegated[7] = json2.Any({
		'kind': json2.Any('person')
	})
	if _, _ := remote.receive(1, site_message(delegated)!) {
		assert false
	}
	remote.receive(1, hello)!
	for nums in [[i64(0), 2], [i64(1), 1], [i64(1), 3], [i64(4294967297), 2]] {
		bad := [json2.Any('F'), json2.Any(2), json2.Any([json2.Any(nums[0])]), json2.Any(nums[1])]
		if _, _ := remote.receive(1, site_message(bad)!) {
			assert false
		}
	}
	rig.count.set(2)!
	assert remote.collect()!.len == 1
	for i in 3 .. 55 {
		rig.count.set(i)!
		assert remote.collect()!.len == 0
	}
	for i in 0 .. 35 { rig.activity.emit(i, i)! }
	events := remote.collect()!
	assert events.len == 32 && rig.activity.dropped() == 3
	for i, event in events {
		fields := chord.decode_binary(event.data)!.tuple
		assert fields[0].str() == 'E' && fields[1].as_array()[0].as_array()[2].int() == i
	}
	if _, _ := remote.receive(1, site_message([json2.Any('a'), json2.Any(33)])!) {
		assert false
	}
	remote.receive(1, site_message([json2.Any('a'), json2.Any(32)])!)!
	assert remote.collect()!.len == 0 && remote.pending == 2
	remote.receive(1, site_message([json2.Any('a')])!)!
	update := remote.collect()!
	assert update.len == 1
	row := chord.decode_binary(update[0].data)!.tuple[1].as_array()[0].as_array()
	assert model.encode(site_value(row[1].as_array()[0].as_array()[1])!) == '[["r",54]]'
	rig.activity.emit(40, 'drop')!
	rig.count.set(55)!
	remote.release(2)
	assert remote.collect()!.len == 0 && rig.stops.len == 1
	if _, _ := remote.receive(1, site_message([json2.Any('a'), json2.Any(1)])!) {
		assert false
	}
}

fn test_stale_updates_cannot_cross_a_new_follow_set() ! {
	mut stream := &ClientStream{}
	stream.follow([1])
	stream.follow([])
	stream.follow([1])
	for marker in [0, 1, 2, 3] {
		row := [json2.Any(2),
			json2.Any([json2.Any([json2.Any(1),
				site_part(json2.Any([json2.Any([json2.Any('r'), json2.Any(marker)])]))])]),
			json2.Any([]json2.Any{}), json2.Any([]json2.Any{}),
			json2.Any([json2.Any([json2.Any(1), json2.Any(marker)])])]
		if marker == 0 {
			stream.receive(row[..2])!
		} else {
			stream.receive(row)!
		}
		if marker < 3 {
			if _ := stream.snapshot() {
				assert false
			}
		}
	}
	stream.receive(model.parse_json('[2,[[1,[0,[["r",99]]]]],[],[],[[1,3]]]')!.as_array())!
	assert stream.snapshot()!.values[1]!.int() == 3
}

fn test_measure_followed_state_and_event_delivery() ! {
	if os.getenv('HASHISH_TEST_STREAMS_BENCH') == '' { return }
	rig := stream_rig()!
	server := test_server(Options{})!
	defer { server.close() or {} }
	client := rig.site(server)!.client('person', 'owner')!
	object := rig.bind(client, [1])!
	mut samples := map[string][]i64{}
	for i in 1 .. 32 {
		mut clock := time.new_stopwatch()
		rig.count.set(100 + i)!
		record := object.updates()!
		state_time := clock.elapsed().nanoseconds()
		assert record.values[1]!.int() == 100 + i
		clock.restart()
		rig.activity.emit(i, 'saved')!
		batch := object.updates()!
		event_time := clock.elapsed().nanoseconds()
		assert batch.events.len == 1 && batch.events[0].at == i
		if i > 1 {
			samples['state'] << state_time
			samples['event'] << event_time
		}
	}
	println(json2.encode(samples))
}

fn test_shared_event_is_one_message_per_connection_and_released_recipients_drop() ! {
	rig := stream_rig()!
	server := test_server(Options{})!
	defer { server.close() or {} }
	mut first := rig.remote(server)!
	defer { first.dispose() }
	mut second := ObjectSession{ site: first.site, req: Probe{first.site.address, 'Bearer ' + server.token('person', 'owner')!, false, ''} }
	defer { second.dispose() }
	hold := hex.decode(stream_trace()!.steps[0].tx)!
	first.receive(1, hold)!
	second.receive(1, hold)!
	mut next := chord.decode_binary(hold)!.tuple.clone()
	next[1] = json2.Any(3)
	first.receive(1, site_message(next)!)!
	rig.activity.emit(11, 'ready')!
	rig.activity.emit(12, 'done')!
	messages := first.collect()!
	assert messages.len == 2 && first.events.pending == 2
	for frame in messages {
		entries := chord.decode_binary(frame.data)!.tuple[1].as_array()
		assert entries.len == 2
		assert entries[0].as_array()[0].int() == 2
		assert entries[1].as_array()[0].int() == 3
	}
	other := second.collect()!
	assert other.len == 2 && chord.decode_binary(other[0].data)!.tuple[1].as_array().len == 1
	rig.activity.emit(13, 'reviewed')!
	first.release(2)
	batch := first.collect()!
	assert batch.len == 1
	last := chord.decode_binary(batch[0].data)!.tuple[1].as_array()
	assert last.len == 1 && last[0].as_array()[0].int() == 3
	first.receive(1, site_message([json2.Any('a'), json2.Any(3)])!)!
	assert first.events.pending == 0 && second.events.pending == 2
}
