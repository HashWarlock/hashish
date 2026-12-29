module testing

import hashish.internal.chord
import json2
import os
import time

const payload_name = 'demo.segments'
const payload_hash = 'a123456789abcdef'
const duplex = PayloadSchema{true,true}

fn next_payload_call(calls chan int) int {
	if calls.len == 0 { return -99 }
	return <-calls
}

fn byte_fixture(calls chan int, revoked chan bool) TestObject {
	return TestObject{
		name: payload_name
		version: 1
		fingerprint: payload_hash
		admit: fn [calls, revoked] (actor Actor, params json2.Any) !ObjectBinding {
			if actor.kind != 'worker' || actor.id != 'billing' || params !is json2.Null {
				return error('denied')
			}
			return ObjectBinding{
				methods: [0,1,2,3,4,5]
				payloads: {
					1: PayloadMethod{duplex, fn [calls] (value Payload) !Payload {
						calls <- 1
						return value
					}}
					2: PayloadMethod{PayloadSchema{true,false}, fn [calls] (value Payload) !Payload {
						calls <- 2
						if value is []u8 { return Payload(value.len) }
						return error('private type detail')
					}}
					3: PayloadMethod{PayloadSchema{false,true}, fn [calls] (value Payload) !Payload {
						calls <- 3
						if value is string { return Payload(value.bytes()) }
						return error('private detail')
					}}
					4: PayloadMethod{duplex, fn [calls, revoked] (value Payload) !Payload {
						calls <- 4
						revoked <- true
						return value
					}}
					5: PayloadMethod{duplex, fn [calls] (_ Payload) !Payload {
						calls <- 5
						return Payload([]u8{len:1048577})
					}}
				}
				live: fn [revoked] () bool { return revoked.len == 0 }
				invoke: fn [calls] (i int, value json2.Any) !json2.Any {
					calls <- i
					return value
				}
				close: fn [calls] () ! { calls <- -1 }
			}
		}
	}
}

fn test_signed_byte_calls_preserve_schema_identity_and_release() ! {
	calls := chan int{cap: 100}
	revoked := chan bool{cap: 1}
	server := test_server(Options{})!
	defer { server.close() or {} }
	site := server.loopback(ListenerOptions{objects:[byte_fixture(calls,revoked)], large_segments:true})!
	other := site.client('person','billing')!
	if _ := other.hold(payload_name,1,payload_hash,json2.null) { assert false }
	client := site.client('worker','billing')!
	obj := client.hold(payload_name,1,payload_hash,json2.null)!
	if _ := obj.call_payload(0, Payload([u8(7)]), duplex) { assert false }
	if _ := obj.call(1,'ordinary') { assert false }
	if _ := obj.call_payload(1, Payload(0), PayloadSchema{false,true}) { assert false }
	if _ := obj.call_payload(6, Payload(0), duplex) { assert false }
	if _ := obj.call_payload(1, payload_record({'\$bytes':Payload(0)}), duplex) { assert false }
	if _ := obj.call_payload(1, Payload([]u8{len:1048577}), duplex) { assert false }
	if _ := obj.call_payload(1, Payload('x'.repeat(16384)), duplex) { assert false }
	assert calls.len == 0
	plain := json2.Any({'\$bytes':json2.Any('ordinary')})
	assert obj.call(0,plain)! == plain && next_payload_call(calls) == 0
	nested := payload_record({'body':payload_list([Payload([u8(0),255]),Payload([]u8{})]),'name':Payload('文')})
	result := obj.call_payload(1,nested,duplex)!
	fields := payload_fields(result)!
	assert payload_items(fields['body']!)!.len == 2
	assert chord.payload_part(result,true)!.segments == [[u8(0),255],[]u8{}]
	assert next_payload_call(calls) == 1
	empty := obj.call_payload(1,Payload(json2.null),duplex)!
	assert empty is json2.Null && next_payload_call(calls) == 1
	upload := obj.call_payload(2,Payload([u8(44),55]),PayloadSchema{true,false})!
	assert chord.payload_part(upload,false)!.value.i64() == 2 && next_payload_call(calls) == 2
	download := obj.call_payload(3,Payload('test'),PayloadSchema{false,true})!
	assert chord.payload_part(download,true)!.segments == ['test'.bytes()] && next_payload_call(calls) == 3
	if _ := obj.call_payload(3,Payload(33),PayloadSchema{false,true}) {
		assert false
	} else { assert err.msg() == unavailable }
	assert next_payload_call(calls) == 3
	if _ := obj.call_payload(5,Payload(0),duplex) { assert false }
	assert next_payload_call(calls) == 5
	// Application errors do not consume the binding or trigger a retry.
	assert obj.call(0, 'still here')!.str() == 'still here' && next_payload_call(calls) == 0
	if _ := obj.call_payload(4,nested,duplex) { assert false }
	assert next_payload_call(calls) == 4 && next_payload_call(calls) == -1
	if _ := obj.call_payload(1,nested,duplex) { assert false }
	obj.release()!
	assert calls.len == 0
	println('Signed-in calls preserved nested segments, empty tables and plain JSON. Revocation suppressed the result and released the object once.')
}

fn test_extended_payload_limit_is_opt_in_and_round_trips_a_full_chunk() ! {
	round_trip_bytes(false)!
	round_trip_bytes(true)!
	println('Byte-for-byte echo from 0 through 1048576 bytes. The default listener kept the original 16384-byte bound.')
}

fn test_bad_segment_references_and_revocation_during_flush() ! {
	calls := chan int{cap: 10}
	revoked := chan bool{cap: 1}
	def := byte_fixture(calls, revoked)
	server := test_server(Options{})!
	defer { server.close() or {} }
	site := server.loopback(ListenerOptions{objects:[def]})!
	req := Probe{site.address,'Bearer '+server.token('worker','billing')!,false,''}
	mut remote := ObjectSession{site:site,req:req}
	defer { remote.dispose() }
	hold := [json2.Any('H'),json2.Any(2),json2.Any(def.name),json2.Any(1),json2.Any(def.fingerprint),
		site_part(json2.null),json2.Any([json2.Any('server'),json2.Any(map[string]json2.Any{})])]
	remote.receive(1,site_message(hold)!)!
	for idx in [1,2] {
		header := [json2.Any('c'),json2.Any(idx),json2.Any(2),json2.Any(1)]
		marker := json2.Any({'\$bytes':json2.Any(2-idx)})
		wire := payload_message(header,chord.PayloadPart{marker,[[u8(1)]],true},false)!
		reply, advance := remote.receive(idx,wire)!
		assert advance && chord.decode_binary(reply)!.tuple[0].str() == if idx == 1 {'e'} else {'r'}
		assert calls.len == idx - 1
	}
	assert remote.release_reply()
	revoked <- true
	remote.collect()!
	assert !remote.release_reply() && calls.len == 2
}

fn round_trip_bytes(extended bool) ! {
	calls := chan int{cap: 80}
	revoked := chan bool{cap: 1}
	server := test_server(Options{})!
	defer { server.close() or {} }
	site := server.loopback(ListenerOptions{objects:[byte_fixture(calls,revoked)], large_segments:extended})!
	client := site.client('worker','billing')!
	obj := client.hold(payload_name,1,payload_hash,json2.null)!
	if !extended {
		if _ := obj.call_payload(1,Payload([]u8{len:16384}),duplex) { assert false }
		assert calls.len == 0
	}
	for size in [0,1,122,126,16300,65535,65536,1048576] {
		if !extended && size > 16300 { continue }
		bytes := []u8{len:size, init:u8(index%251)}
		got := obj.call_payload(1,Payload(bytes),duplex) or {
			return error('echo size '+size.str()+', extended '+extended.str()+', calls '+calls.len.str()+', closed '+client.state.closed.str())
		}
		if got is []u8 { assert got == bytes } else { assert false }
		assert next_payload_call(calls) == 1
	}
	if extended && os.getenv('HASHISH_PAYLOAD_BENCH') == '1' {
		bytes := []u8{len:1048576, init:u8(index%251)}
		mut samples := []i64{}
		for i in 0 .. 33 {
			timer := time.new_stopwatch()
			got := obj.call_payload(1,Payload(bytes),duplex)!
			elapsed := timer.elapsed().nanoseconds()
			if got is []u8 { assert got == bytes } else { assert false }
			assert next_payload_call(calls) == 1
			if i >= 3 { samples << elapsed }
		}
		println(json2.encode({'round_trip_ns':samples}))
	}
	obj.release()!
	assert next_payload_call(calls) == -1
	assert calls.len == 0
}
