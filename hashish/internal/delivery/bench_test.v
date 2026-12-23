module delivery

import hashish.internal.inventory
import hashish.internal.model { encode, field, parse_json }
import json2
import os
import time

// Measure validation, all six stages per service, guidance and commitments.
// Source normalization and transport serialization are outside this timer.
fn test_delivery_benchmark() ! {
	if os.getenv('HASHISH_DELIVERY_BENCH') != '1' { return }
	raw := parse_json($embed_file('@VMODROOT/products/fixtures/portfolio.json').to_string())!
	input := inventory.normalize(raw)!
	expected := run(input)!
	mut timer := time.new_stopwatch()
	mut samples := []i64{}
	mut total := i64(0)
	for i in 0 .. 45 {
		timer.restart()
		result := run(input)!
		ns := timer.elapsed().nanoseconds()
		assert field(result.as_map(), 'digest') == field(expected.as_map(), 'digest')
		if i < 5 { continue }
		total += ns
		samples << ns
	}
	samples.sort()
	println(encode(json2.Any({
		'samples':       json2.Any(samples.len)
		'summary':       field(expected.as_map(), 'summary')
		'inputBytes':    encode(input).len
		'outputBytes':   encode(expected).len
		'digest':        field(expected.as_map(), 'digest')
		'p50Ms':         f64(samples[19]) / 1e6
		'p95Ms':         f64(samples[37]) / 1e6
		'maxMs':         f64(samples.last()) / 1e6
		'runsPerSecond': f64(samples.len) * 1e9 / f64(total)
	})))
}
