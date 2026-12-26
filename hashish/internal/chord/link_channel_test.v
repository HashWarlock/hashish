module chord

// Exercises the ordered behaviors in Pi packages/chord/test/link/channel.test.ts
// without wall time, callbacks, sockets or a process-global timer.
import json2

const channel_test_local = '00000000-0000-7000-8000-000000000000'
const channel_test_remote = '00000000-0000-7000-8000-000000000001'
const channel_test_codecs = [LinkCodec.text, .binary]

fn channel_test_hello(codec LinkCodec, protocol int) ![]u8 {
	return codec.encode(LinkFrame{
		tuple: [json2.Any('h'), json2.Any(protocol), json2.Any(channel_test_remote)]
	})!
}

fn channel_test_wire(codec LinkCodec, tuple string) ![]u8 {
	return codec.encode(decode_text(tuple.bytes())!)!
}

fn channel_test_open(codec LinkCodec) !LinkChannel {
	mut c := link_channel(LinkChannelOptions{ codec: codec, incarnation: channel_test_local }, 0)!
	c.start()!
	started := c.receive(channel_test_hello(codec, link_protocol)!, 0)!
	assert started.len == 1 && started[0].kind == .opened
	assert c.status().peer == channel_test_remote && c.status().peer_calls == none
	return c
}

fn test_link_channel_hello_queue_and_bidirectional_delivery() ! {
	for codec in channel_test_codecs {
		mut a := link_channel(LinkChannelOptions{
			codec:       codec
			incarnation: channel_test_local
			calls:       i64(128)
		}, 0)!
		mut b := link_channel(LinkChannelOptions{ codec: codec, incarnation: channel_test_remote }, 0)!
		assert a.status().state == .idle
		first := decode_text('["R",2]'.bytes())!
		second := decode_text('["@",1,["r",0,[0,{"$bytes":0}],[3]]]\nxyz'.bytes())!
		assert a.send(first)!.len == 0
		a_start := a.start()!
		assert a_start.len == 1 && a_start[0].kind == .write
		hello := codec.decode(a_start[0].data)!.tuple
		assert hello.len == 4 && hello[0].str() == 'h' && hello[1].int() == link_protocol
		assert hello[2].str() == channel_test_local && hello[3].int() == 128
		assert a.status().state == .greeting && a.status().peer == ''
		assert a.send(second)!.len == 0
		assert a.status().queued_frames == 2
		assert a.status().sent_bytes == u64(a_start[0].data.len + a.status().queued_bytes)
		b_start := b.start()!
		assert b.receive(a_start[0].data, 1)![0].kind == .opened
		assert b.status().peer == channel_test_local && b.status().peer_calls? == 128
		flushed := a.receive(b_start[0].data, 1)!
		assert flushed.map(it.kind) == [LinkEffectKind.write, .write, .opened]
		assert a.status().state == .open && a.status().peer_calls == none
		assert a.status().queued_frames == 0 && a.status().queued_bytes == 0
		assert a.status().sent_bytes == u64(a_start[0].data.len + flushed[0].data.len + flushed[1].data.len)
		msg := b.receive(flushed[0].data, 2)![0]
		assert msg.kind == .message && msg.frame.tuple[1].int() == 2
		assert b.receive(flushed[1].data, 3)!.len == 0
		assert b.status().received_bytes == a.status().sent_bytes
		next := b.resume(msg.token, true)![0]
		assert next.kind == .message && next.frame.tuple[0].str() == '@'
		assert next.frame.segments == ['xyz'.bytes()]
		assert b.resume(next.token, true)!.len == 0
		assert a.send(first)![0].data == flushed[0].data
	}
}

fn test_link_channel_protocol_failures_close_once_without_leaking_payloads() ! {
	for codec in channel_test_codecs {
		other := if codec == .text { LinkCodec.binary } else { LinkCodec.text }
		for bad in [
			channel_test_hello(codec, 3)!,
			channel_test_hello(codec, link_protocol + 1)!,
			channel_test_hello(other, link_protocol)!,
			channel_test_wire(codec, '["R",1]')!,
			'["h",5,"PRIVATE"]'.bytes(),
			[]u8{},
		] {
			mut c := link_channel(LinkChannelOptions{ codec: codec, incarnation: channel_test_local }, 0)!
			c.start()!
			c.fence(1)!
			closed := c.receive(bad, 1)!
			assert closed.len == 1 && closed[0].kind == .closed && closed[0].reason == .protocol
			assert closed[0].problem.len > 0 && !closed[0].problem.contains('PRIVATE')
			assert c.status().received_bytes == u64(bad.len)
			assert c.status().queued_frames == 0 && c.status().fences == 0
			assert c.receive(bad, 2)!.len == 0 && c.status().received_bytes == u64(bad.len)
			assert c.close()!.len == 0 && c.peer_closed()!.len == 0
			assert c.status().state == .closed && c.status().reason == .protocol
		}
		for bad in [channel_test_hello(codec, link_protocol)!, '["e",0,{"kind":"PRIVATE"}]'.bytes(),
			[u8(255)], []u8{len: max_link_bytes + 1}] {
			mut c := channel_test_open(codec)!
			closed := c.receive(bad, 1)!
			assert closed.len == 1 && closed[0].reason == .protocol
			assert !closed[0].problem.contains('PRIVATE') && c.status().peer == ''
		}
	}
}

fn test_link_channel_heartbeat_and_pause() ! {
	for codec in channel_test_codecs {
		mut quiet := link_channel(LinkChannelOptions{ codec: codec, incarnation: channel_test_local }, 10)!
		quiet.start()!
		assert quiet.tick(30_009, 0)!.len == 0
		assert quiet.tick(30_010, 0)![0].reason == .heartbeat
		assert quiet.tick(30_011, 0)!.len == 0
		mut c := channel_test_open(codec)!
		ping := channel_test_wire(codec, '["p"]')!
		pong := channel_test_wire(codec, '["P"]')!
		before := c.status()
		assert c.tick(14_999, 0)!.len == 0
		assert c.tick(15_000, 0)![0].data == ping
		assert c.tick(27_000, 0)!.len == 0
		assert c.receive(ping, 28_000)![0].data == pong
		assert c.status().sent_bytes == before.sent_bytes + u64(ping.len + pong.len)
		assert c.status().received_bytes == before.received_bytes + u64(ping.len)
		assert c.tick(31_000, 0)!.len == 0
		assert c.tick(631_000, 600_000)![0].data == ping
		assert c.tick(645_999, 0)!.len == 0
		assert c.tick(646_000, 0)![0].reason == .heartbeat
		mut busy := channel_test_open(codec)!
		for i in 1 .. 14 {
			assert busy.receive(ping, i * 5000)![0].data == pong
			assert busy.tick(i * 5000, 0)!.len == 0
		}
		assert busy.tick(665_000, 600_000)![0].data == ping
		assert busy.receive(pong, 665_001)!.len == 0
		assert busy.tick(680_000, 0)!.len == 0
		assert busy.status().state == .open
	}
}

fn test_link_channel_fences_track_their_own_pongs() ! {
	for codec in channel_test_codecs {
		mut c := channel_test_open(codec)!
		ping := channel_test_wire(codec, '["p"]')!
		pong := channel_test_wire(codec, '["P"]')!
		assert c.receive(pong, 0)!.len == 0
		assert c.tick(15_000, 0)![0].data == ping
		for token in [u64(10), 20, 30] {
			assert c.fence(token)![0].data == ping
		}
		c.cancel_fence(20)
		assert c.receive(pong, 15_001)!.len == 0
		first := c.receive(pong, 15_002)!
		assert first.len == 1 && first[0].kind == .fenced && first[0].token == 10
		assert c.receive(pong, 15_003)!.len == 0
		assert c.receive(pong, 15_004)![0].token == 30
		assert c.status().fences == 0
		// A pong waiting behind a paused handler predates this fence.
		msg := c.receive(channel_test_wire(codec, '["R",1]')!, 15_005)![0]
		assert c.receive(pong, 15_006)!.len == 0
		c.fence(40)!
		assert c.resume(msg.token, true)!.len == 0
		assert c.receive(pong, 15_007)![0].token == 40
		c.fence(50)!
		assert c.close()![0].reason == .local
		assert c.receive(pong, 15_008)!.len == 0 && c.status().fences == 0
	}
}

fn test_link_channel_saturates_silence_and_never_reuses_a_token() ! {
	for codec in channel_test_codecs {
		mut timed := channel_test_open(codec)!
		timed.tick(1, 1)!
		assert timed.silent_ms == 15000
		assert timed.tick(max_i64, 0)![0].reason == .heartbeat
		assert timed.silent_ms == max_i64
		mut c := channel_test_open(codec)!
		c.pings = max_u64 - 1
		c.pongs = max_u64 - 1
		assert c.fence(7)!.len == 1
		before := c.status()
		if _ := c.fence(8) { assert false }
		assert c.status() == before
		pong := channel_test_wire(codec, '["P"]')!
		assert c.receive(pong, 0)![0].token == 7
		assert c.receive(pong, 0)!.len == 0 && c.pongs == max_u64
		assert c.tick(15000, 0)![0].reason == .protocol
		assert c.pings == max_u64
		mut handler := channel_test_open(codec)!
		handler.deliveries = max_u64
		frame := channel_test_wire(codec, '["R",1]')!
		assert handler.receive(frame, 0)![0].reason == .protocol
		assert handler.deliveries == max_u64 && !handler.waiting
	}
}

fn test_link_channel_async_ordering_and_owned_input() ! {
	for codec in channel_test_codecs {
		mut c := channel_test_open(codec)!
		one := c.receive(channel_test_wire(codec, '["R",1]')!, 0)![0]
		mut delayed := []u8{cap: 4096}
		delayed << channel_test_wire(codec, '["R",2]')!
		assert c.receive(delayed, 14_000)!.len == 0
		assert c.queue[0].data.cap == delayed.len
		delayed[0] = 255
		assert c.receive(channel_test_wire(codec, '["p"]')!, 28_000)!.len == 0
		assert c.receive(channel_test_wire(codec, '["R",3]')!, 42_000)!.len == 0
		assert c.status().waiting && c.status().queued_frames == 3
		assert c.tick(43_000, 0)!.len == 0
		two := c.resume(one.token, true)!
		assert two.len == 1 && two[0].frame.tuple[1].int() == 2
		if _ := c.resume(one.token, false) {
			assert false
		}
		assert c.status().queued_frames == 2 && c.status().waiting
		three := c.resume(two[0].token, true)!
		assert three.len == 2 && three[0].data == channel_test_wire(codec, '["P"]')!
		assert three[1].kind == .message && three[1].frame.tuple[1].int() == 3
		assert c.status().queued_bytes == 0
		assert c.receive([u8(255)], 43_001)!.len == 0
		assert c.resume(three[1].token, true)![0].reason == .protocol
		assert !c.status().waiting && c.status().queued_frames == 0
	}
}

fn test_link_channel_drops_held_messages_after_rejection_or_disconnect() ! {
	for codec in channel_test_codecs {
		for rejected in [false, true] {
			mut c := channel_test_open(codec)!
			msg := c.receive(channel_test_wire(codec, '["R",0]')!, 0)![0]
			assert c.receive(channel_test_wire(codec, '["p"]')!, 1)!.len == 0
			if rejected {
				assert c.resume(msg.token, false)![0].reason == .protocol
			} else {
				assert c.peer_closed()![0].reason == .peer
			}
			assert !c.status().waiting && c.status().queued_bytes == 0
			assert c.resume(msg.token, true)!.len == 0
			assert c.send(LinkFrame{})!.len == 0 && c.fence(4)!.len == 0
		}
	}
}

fn test_link_channel_bounds_and_local_refusals() ! {
	options := LinkChannelOptions{
		incarnation:      channel_test_local
		max_queue_frames: 1
		max_queue_bytes:  12
		max_fences:       1
		ping_ms:          10
		close_ms:         30
	}
	for bad in [
		LinkChannelOptions{ ...options, max_queue_frames: 131_073 },
		LinkChannelOptions{ ...options, max_queue_bytes: 0 },
		LinkChannelOptions{ ...options, max_fences: 1_025 },
		LinkChannelOptions{ ...options, ping_ms: 30 },
		LinkChannelOptions{ ...options, calls: i64(0) },
		LinkChannelOptions{ ...options, incarnation: 'abc' },
	] {
		if _ := link_channel(bad, 0) {
			assert false
		}
	}
	mut c := link_channel(options, 0)!
	hello := channel_test_hello(.text, link_protocol)!
	if _ := c.receive(hello, 0) {
		assert false
	}
	c.start()!
	if _ := c.start() {
		assert false
	}
	if _ := c.send(LinkFrame{}) {
		assert false
	}
	if _ := c.send(decode_text('["p"]'.bytes())!) {
		assert false
	}
	if _ := c.send(decode_text('["R",123456789]'.bytes())!) {
		assert false
	}
	if _ := c.fence(0) {
		assert false
	}
	assert c.fence(9)!.len == 0
	if _ := c.fence(9) {
		assert false
	}
	if _ := c.fence(10) {
		assert false
	}
	queued := c.status()
	if _ := c.send(decode_text('["R",1]'.bytes())!) {
		assert false
	}
	assert c.status() == queued
	assert c.receive(hello, 1)!.map(it.kind) == [LinkEffectKind.write, .opened]
	assert c.receive('["P"]'.bytes(), 2)![0].token == 9
	if _ := c.receive(hello, 1) {
		assert false
	}
	if _ := c.tick(1, 0) {
		assert false
	}
	if _ := c.tick(2, 3) {
		assert false
	}
	assert c.tick(12, 0)![0].data == '["p"]'.bytes()
	msg := '["R",0]'.bytes()
	assert c.receive(msg, 13)![0].kind == .message
	assert c.receive(msg, 14)!.len == 0
	assert c.receive('["p"]'.bytes(), 15)![0].reason == .protocol
	mut tiny := link_channel(LinkChannelOptions{ ...options, max_queue_bytes: 1 }, 0)!
	tiny.start()!
	tiny.receive(hello, 0)!
	tiny.receive(msg, 1)!
	assert tiny.receive(msg, 2)![0].reason == .protocol
}

fn test_link_channel_repeated_pauses_drain_a_long_queue() ! {
	mut c := channel_test_open(.binary)!
	one := channel_test_wire(.binary, '["R",1]')!
	mut token := c.receive(one, 0)![0].token
	for _ in 0 .. 70_000 {
		assert c.receive(one, 1)!.len == 0
	}
	assert c.status().queued_frames == 70_000
	for _ in 0 .. 70_000 {
		next := c.resume(token, true)![0]
		assert next.kind == .message && next.token == token + 1
		token = next.token
	}
	assert c.resume(token, true)!.len == 0
	assert !c.status().waiting && c.status().queued_bytes == 0
}
