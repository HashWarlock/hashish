module guidance

import hashish.internal.model { encode, field }
import json2
import os
import time

fn distribution(times []i64) json2.Any {
	mut sorted := times.clone()
	sorted.sort()
	mut total := i64(0)
	for ns in sorted { total += ns }
	n := sorted.len
	return {
		'samples':      json2.Any(n)
		'p50Us':        f64(sorted[(n * 50 + 99) / 100 - 1]) / 1000
		'p95Us':        f64(sorted[(n * 95 + 99) / 100 - 1]) / 1000
		'p99Us':        f64(sorted[(n * 99 + 99) / 100 - 1]) / 1000
		'maxUs':        f64(sorted.last()) / 1000
		'opsPerSecond': f64(n) * 1e9 / f64(total)
	}
}

// Time in-process evaluation only. Keep initialization, serialization,
// CLI startup and network operations out of the warm samples.
fn test_guidance_benchmark() ! {
	if os.getenv('HASHISH_GUIDANCE_BENCH') != '1' { return }
	mut timer := time.new_stopwatch()
	first := catalog('', 10)!
	init_ns := timer.elapsed().nanoseconds()
	mut search := []i64{}
	mut review := []i64{}
	mut saturated := []i64{}
	mut cited := []i64{}
	common := ['API', 'OAuth', 'PII']
	line := vocabulary.keys().join(' ') + ' '
	full := []string{len: 64, init: line + 'x'.repeat(4096 - line.len)}
	index := standards()!
	mut references := []string{}
	for i := 0; i < index.controls.len; i += 128 {
		chunk := index.controls[i..int_min(i + 128, index.controls.len)]
		references << chunk.map('[' + it.id + ']').join(' ')
	}
	mut report := json2.Any(json2.null)
	mut large := json2.Any(json2.null)
	for i in 0 .. 220 {
		timer.restart()
		page := catalog('NIST access', 10)!
		search_ns := timer.elapsed().nanoseconds()
		timer.restart()
		report = decide('verify', 'handoff', 'review', common)!
		review_ns := timer.elapsed().nanoseconds()
		timer.restart()
		large = decide('release', 'handoff', 'review', full)!
		full_ns := timer.elapsed().nanoseconds()
		timer.restart()
		all := decide('verify', 'handoff', 'review', references)!
		cited_ns := timer.elapsed().nanoseconds()
		assert field(page.as_map(), 'matches').int() >= 10
		assert field(large.as_map(), 'considerations').as_array().len == 8
		assert field(all.as_map(), 'explicitMatches').int() == index.controls.len
		assert field(all.as_map(), 'explicitSelected').int() == 8
		if i < 20 { continue }
		search << search_ns
		review << review_ns
		saturated << full_ns
		cited << cited_ns
	}
	println(encode(json2.Any({
		'catalogDigest':  json2.Any(catalog_digest())
		'controls':       field(first.as_map(), 'total')
		'initialQueryUs': f64(init_ns) / 1000
		'search':         distribution(search)
		'decision':       distribution(review)
		'decisionBytes':  encode(report).len
		'decisionRounds': field(report.as_map(), 'iterations')
		'allCitations':   distribution(cited)
		'full256KiB':     distribution(saturated)
		'fullBytes':      encode(large).len
		'fullRounds':     field(large.as_map(), 'iterations')
	})))
}
