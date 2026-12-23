module chord

import encoding.hex
import hashish.internal.model { encode }
import json2
import os
import time

const link_bench_warmup = 10
const link_bench_samples = 100

// V builds each test file separately. Load just the frames from the same
// embedded fixture as link_conformance_test.v, including opaque deflated parts.
struct LinkBenchCorpus {
	revision string
	frames   []LinkBenchFrame
}

struct LinkBenchFrame {
	tuple    string
	binary   string
	split    bool
	segments []string
}

// Each sample covers one complete corpus. The codecs validate on both
// decode and encode. Exclude fixture setup, verification and statistics.
fn link_bench_row(codec LinkCodec, input [][]u8) !json2.Any {
	mut bytes := 0
	for frame in input {
		bytes += frame.len
	}
	mut durations := []i64{cap: link_bench_samples}
	for batch in 0 .. link_bench_warmup + link_bench_samples {
		mut output := [][]u8{len: input.len}
		timer := time.new_stopwatch()
		match codec {
			.text {
				for i, frame in input {
					output[i] = encode_text(decode_text(frame)!)!
				}
			}
			.binary {
				for i, frame in input {
					output[i] = encode_binary(decode_binary(frame)!)!
				}
			}
		}
		elapsed := timer.elapsed().nanoseconds()
		for i, frame in input {
			assert output[i] == frame, '${codec} batch ${batch} frame ${i}'
		}
		if batch >= link_bench_warmup {
			durations << elapsed
		}
	}
	// Preserve sample order. Compute nearest-rank percentiles on a copy.
	mut sorted := durations.clone()
	sorted.sort()
	n := durations.len
	return {
		'ns':    json2.Any(durations.map(json2.Any(it)))
		'p50Ns': json2.Any(sorted[(n * 50 + 99) / 100 - 1])
		'p95Ns': json2.Any(sorted[(n * 95 + 99) / 100 - 1])
		'p99Ns': json2.Any(sorted[(n * 99 + 99) / 100 - 1])
		'bytes': json2.Any(bytes)
	}
}

fn test_chord_link_benchmark() ! {
	if os.getenv('HASHISH_LINK_BENCH') != '1' { return }
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-link.json').to_string()
	corpus := json2.decode[LinkBenchCorpus](raw, strict: true)!
	assert corpus.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert corpus.frames.len == 85
	mut text := [][]u8{}
	mut binary := [][]u8{}
	for sample in corpus.frames {
		mut wire := sample.tuple.bytes()
		if sample.split {
			wire << `\n`
			for segment in sample.segments {
				wire << hex.decode(segment)!
			}
		}
		text << wire
		binary << hex.decode(sample.binary)!
	}
	text_stats := link_bench_row(.text, text)!
	binary_stats := link_bench_row(.binary, binary)!
	println(encode(json2.Any({
		'revision': json2.Any(corpus.revision)
		'count':    json2.Any(corpus.frames.len)
		'warmup':   json2.Any(link_bench_warmup)
		'samples':  json2.Any(link_bench_samples)
		'text':     text_stats
		'binary':   binary_stats
	})))
}
