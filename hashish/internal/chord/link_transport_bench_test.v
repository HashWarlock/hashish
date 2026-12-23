module chord

import hashish.internal.model { encode }
import json2
import os
import time

const transport_bench_warmup = 10
const transport_bench_samples = 100

struct TransportBenchPin {
	revision string
}

struct TransportBenchReplies {
mut:
	frames [][]u8
}

// A batch queues all requests, pumps them through the echo listener, then
// pumps their replies through the receiving listener. Include transport
// ownership copies. Exclude construction, data generation and verification.
fn transport_bench_row(requests int, frame_bytes int) json2.Any {
	mut payloads := [][]u8{cap: requests}
	for i in 0 .. requests {
		// Distinct first bytes expose reordering, even for the 256-frame run.
		payloads << []u8{len: frame_bytes, init: u8((i + index * 31 + (index >> 8)) & 255)}
	}
	mut client, mut server := memory_link_pair()
	mut replies := &TransportBenchReplies{}
	server.on_message(fn [mut server] (frame []u8) {
		server.send(frame)
	})
	client.on_message(fn [mut replies] (frame []u8) {
		replies.frames << frame
	})
	mut durations := []i64{cap: transport_bench_samples}
	for batch in 0 .. transport_bench_warmup + transport_bench_samples {
		replies.frames = [][]u8{cap: requests}
		timer := time.new_stopwatch()
		for frame in payloads {
			client.send(frame)
		}
		outward := server.pump(requests)
		inward := client.pump(requests)
		elapsed := timer.elapsed().nanoseconds()
		assert outward == requests && inward == requests && client.pending() == 0
		assert !client.is_closed() && !server.is_closed() && replies.frames.len == requests
		for i, expected in payloads {
			assert replies.frames[i] == expected, 'Batch ${batch}, reply ${i}'
		}
		if batch >= transport_bench_warmup {
			durations << elapsed
		}
	}
	client.close()
	assert server.pump(1) == 1 && server.is_closed()

	// Raw nanoseconds stay in sample order. Percentiles use nearest rank.
	mut sorted := durations.clone()
	sorted.sort()
	n := durations.len
	return {
		'requests':   json2.Any(requests)
		'frameBytes': json2.Any(frame_bytes)
		'bytes':      json2.Any(2 * requests * frame_bytes)
		'ns':         json2.Any(durations.map(json2.Any(it)))
		'p50Ns':      json2.Any(sorted[(n * 50 + 99) / 100 - 1])
		'p95Ns':      json2.Any(sorted[(n * 95 + 99) / 100 - 1])
		'p99Ns':      json2.Any(sorted[(n * 99 + 99) / 100 - 1])
	}
}

fn test_chord_transport_benchmark() ! {
	if os.getenv('HASHISH_TRANSPORT_BENCH') != '1' { return }
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-transports.json').to_string()
	pin := json2.decode[TransportBenchPin](raw, strict: true)!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	small := transport_bench_row(256, 64)
	large := transport_bench_row(8, 65_536)
	println(encode(json2.Any({
		'revision': json2.Any(pin.revision)
		'warmup':   json2.Any(transport_bench_warmup)
		'samples':  json2.Any(transport_bench_samples)
		'small':    small
		'large':    large
	})))
}
