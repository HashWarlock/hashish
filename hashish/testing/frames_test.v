module testing

import encoding.hex
import hashish.internal.chord
import json2
import os
import time

struct FrameWire {
	binary string
}

struct FrameWires {
	revision string
	frames   []FrameWire
}

struct FrameSnapshot {
	action string
	text   string
	value  int
	sent   []int
	held   []int
	holds  int
}

struct PageRecordings {
	revision string
	frames   []SentFrame
	traces   [][]FrameSnapshot
}

fn test_pinned_browser_and_stand_in_frames() ! {
	link := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-link.json').to_string()
	page := $embed_file('@VMODROOT/hashish/testing/testdata/pi-page-frames.json').to_string()
	raw := json2.decode[FrameWires](link)!
	refs := json2.decode[PageRecordings](page, strict: true)!
	assert raw.revision == refs.revision && refs.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert raw.frames.len == 85 && refs.frames.len == 85
	assert refs.traces.len == 6
	mut wire := [][]u8{}
	for i, data in raw.frames {
		packet := hex.decode(data.binary)!
		wire << packet
		actual := frame_of(packet)
		if i == 57 {
			// This traced hold is not a page hold. Pi's projection treats
			// the trace header and fingerprint as part of its contract.
			assert packet[0] == 0x41
			assert refs.frames[i].contract.contains('pi-memory-trace')
			assert actual == SentFrame{}
			assert chord.decode_binary(packet)!.tuple[2].str() == 'app.notes'
		} else {
			assert actual == refs.frames[i], 'wire ${i}'
		}
	}
	mut snapshots := 0
	for trace in refs.traces {
		delivered := chan string{cap: trace.len}
		record := recorded_link(fn [delivered] (data []u8) ! { delivered <- hex.encode(data) })
		mut prior := 0
		for step in trace {
			match step.action {
				'send' { record.send(wire[step.value])! }
				'gate' { record.gate(step.text)! }
				'partial' { record.release_count(step.value)! }
				'all' { record.release()! }
				else { return error('unknown test step') }
			}
			assert record.sent() == step.sent.map(refs.frames[it])
			assert record.held() == step.held.map(refs.frames[it])
			assert record.gated() == (step.held.len > 0)
			assert record.holds().len == step.holds
			assert delivered.len == step.sent.len - prior
			for id in step.sent[prior..] {
				bytes := <-delivered
				assert bytes == raw.frames[id].binary
			}
			prior = step.sent.len
			snapshots++
		}
	}
	assert snapshots == 58
}

fn test_frame_observer_rejects_truncated_or_non_page_holds() ! {
	plain := hex.decode('01ac02096170702e6e6f746573020123456789abcdef107b226964223a317d')!
	assert frame_of(plain) == SentFrame{'hold', 300, 'app.notes', '{"id":1}'}
	for i in 0 .. plain.len {
		assert frame_of(plain[..i]) == SentFrame{}
	}
	for data in ['02ffffffffffffffff', '0100ffffffffffffff0f', '010001ff00000000000000000000',
		'010001610000000000000000000301', '0100016100000000000000000002ff'] {
		assert frame_of(hex.decode(data)!) == SentFrame{}
	}
	assert frame_of(hex.decode('02ffffffffffffff0f')!).id == 9007199254740991
}

fn test_frame_transport_owns_bytes_and_observes_real_link() ! {
	mut sender, mut receiver := chord.memory_link_pair()
	observed := chan string{cap: 3}
	receiver.on_message(fn [observed] (data []u8) { observed <- hex.encode(data) })
	link := recorded_link(fn [mut sender] (data []u8) ! { sender.send(data) })
	link.gate('app.notes')!
	mut hold := hex.decode('01ac02096170702e6e6f746573020123456789abcdef107b226964223a317d06736572766572027b7d00')!
	original := hex.encode(hold)
	link.send(hold)!
	hold[0] = 0
	link.send([u8(2), 1])!
	assert sender.pending() == 0
	link.release_count(1)!
	assert sender.pump(3) == 1
	first := <-observed
	assert first == original
	assert link.holds()[0].contract == 'app.notes'
	link.send([u8(2), 2])!
	assert sender.pending() == 0
	link.release()!
	assert sender.pump(3) == 2
	second := <-observed
	third := <-observed
	assert second == '0201' && third == '0202'
	sender.close()
	sender.pump(2)
}

fn test_frame_failure_keeps_only_unaccepted_suffix() ! {
	attempts := chan int{cap: 6}
	link := recorded_link(fn [attempts] (data []u8) ! {
		if data[1] == 2 && attempts.len == 1 {
			attempts <- -2
			return error('private adapter error')
		}
		attempts <- int(data[1])
	})
	link.gate('')!
	for i in 1 .. 4 { link.send([u8(2), u8(i)])! }
	mut refused := false
	link.release() or {
		assert err.msg() == frame_refused
		refused = true
	}
	assert refused && link.gated()
	assert link.sent().map(it.id) == [i64(1)]
	assert link.held().map(it.id) == [i64(2), 3]
	link.send([u8(2), 4])!
	link.release()!
	assert !link.gated()
	assert link.sent().map(it.id) == [i64(1), 2, 3, 4]
	assert attempts.len == 5
	for expected in [1, -2, 2, 3, 4] {
		got := <-attempts
		assert got == expected
	}
}

fn test_frame_busy_and_admission_limits() ! {
	arrived := chan bool{cap: 1}
	allow := chan bool{cap: 1}
	r := recorded_link(fn [arrived, allow] (_ []u8) ! {
		arrived <- true
		select {
			_ := <-allow {
			}
			5 * time.second {
				return error('timed out')
			}
		}
	})
	r.gate('')!
	r.send([u8(2), 1])!
	pending := spawn r.release()
	_ := <-arrived
	assert r.held().len == 1 && r.sent().len == 0
	if _ := r.send([u8(2), 2]) {
		assert false
	}
	if _ := r.release_count(1) {
		assert false
	}
	if _ := r.gate('again') {
		assert false
	}
	allow <- true
	pending.wait()!
	assert !r.gated()
	queue := recorded_link(fn (_ []u8) ! {})
	if _ := queue.gate('x'.repeat(4097)) {
		assert false
	}
	queue.gate('')!
	for _ in 0 .. 4096 { queue.send([u8(2), 3])! }
	if _ := queue.send([u8(2), 4]) {
		assert false
	}
	queue.release()!
	assert queue.sent().len == 4096
	if _ := queue.send([u8(2), 5]) {
		assert false
	}
	big := recorded_link(fn (_ []u8) ! {})
	block := []u8{len: 4194304}
	big.send(block)!
	big.send(block)!
	if _ := big.send([u8(1)]) {
		assert false
	}
}

fn test_frame_gate_cost() ! {
	if os.getenv('HASHISH_TEST_FRAMES_BENCH') != '1' { return }
	payload := hex.decode('01ac02096170702e6e6f746573020123456789abcdef107b226964223a317d06736572766572027b7d00')!
	mut elapsed := map[string][]i64{}
	for operation in ['direct', 'drain', 'partial'] {
		for i in 0 .. 33 {
			q := recorded_link(fn (_ []u8) ! {})
			clock := time.new_stopwatch()
			if operation != 'direct' { q.gate('app.notes')! }
			for _ in 0 .. 64 { q.send(payload)! }
			if operation == 'partial' { q.release_count(16)! }
			if operation != 'direct' { q.release()! }
			ns := clock.elapsed().nanoseconds()
			assert q.holds().len == 64 && !q.gated()
			if i >= 3 { elapsed[operation] << ns }
		}
	}
	println(json2.encode(elapsed))
}
