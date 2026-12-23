module chord

import hashish.internal.model { encode, sha }
import json2
import os
import rand
import time

fn distribution(durations []i64) json2.Any {
	mut sorted := durations.clone()
	sorted.sort()
	mut total := i64(0)
	for n in sorted { total += n }
	n := sorted.len
	return {
		'p50Us':          json2.Any(f64(sorted[(n * 50 + 99) / 100 - 1]) / 1000)
		'p95Us':          json2.Any(f64(sorted[(n * 95 + 99) / 100 - 1]) / 1000)
		'p99Us':          json2.Any(f64(sorted[(n * 99 + 99) / 100 - 1]) / 1000)
		'maxUs':          json2.Any(f64(sorted[n - 1]) / 1000)
		'opsPerSecond':   json2.Any(i64(f64(n) * 1e9 / f64(total)))
	}
}

// Run independently of CI. Always use a fresh private store. Timings cover
// connection open, locking, serialization, validation, I/O and close, but
// exclude creation of fixtures and assertions on the returned data.
fn test_chord_benchmark() ! {
	if os.getenv('HASHISH_CHORD_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'chord-bench-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	samples, warmup := 256, 16
	mut writes := []i64{}
	mut loads := []i64{}
	mut reads := []i64{}
	mut pages := []i64{}
	mut lookups := []i64{}
	for i in 0 .. samples + warmup {
		name := 'entry-' + i.str()
		docs := {
			'summary': json2.Any('Vroom')
			name:      json2.Any('x'.repeat(1024))
		}
		fingerprint := sha(name)
		mut timer := time.new_stopwatch()
		receipt := commit(root, 'demo', 'room', i, name, fingerprint, docs, [])!
		write_ns := timer.elapsed().nanoseconds()
		timer.restart()
		retry := lookup(root, 'demo', 'room', name, fingerprint)!
		retry_ns := timer.elapsed().nanoseconds()
		timer.restart()
		one := select_docs(root, 'demo', 'room', ['summary'])!
		select_ns := timer.elapsed().nanoseconds()
		timer.restart()
		page := watch(root, 'demo', 'room', i, 1)!
		watch_ns := timer.elapsed().nanoseconds()
		timer.restart()
		all := read(root, 'demo', 'room')!
		read_ns := timer.elapsed().nanoseconds()
		assert receipt == Receipt{i + 1,false} && retry == Receipt{i + 1,true}
		assert one.docs.len == 1 && one.revision == receipt.revision
		assert all.docs.len == i + 2 && all.revision == receipt.revision
		assert page.len == 1 && page[0].revision == receipt.revision
		if i >= warmup {
			writes << write_ns
			lookups << retry_ns
			loads << select_ns
			pages << watch_ns
			reads << read_ns
		}
	}
	summary, full := distribution(loads), distribution(reads)
	println(encode(json2.Any({
		'samples':     json2.Any(samples)
		'warmup':      json2.Any(warmup)
		'commit':      distribution(writes)
		'lookup':      distribution(lookups)
		'selectOne':   summary
		'watchOne':    distribution(pages)
		'readAll':     full
		'readAllToSelectOneMedianRatio': json2.Any(full.as_map()['p50Us']!.f64() / summary.as_map()['p50Us']!.f64())
		'store':       metrics(root, 'demo')!
	})))
}
