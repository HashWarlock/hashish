module chord

import hashish.internal.model { encode }
import json2

// Keep one encoder per ordered subscriber and document. A replacement is
// self-contained so it can restart a stream after a gap or a lost connection.
pub struct DeltaEncoder {
mut:
	seen map[string]int
	next int
	size int
}

// Encode the explicit tuples produced by watch_delta. Preserve the original
// batches for subscribers that prefer independently replayable pages.
pub fn (mut encoder DeltaEncoder) batch(ops []json2.Any) ![]json2.Any {
	if ops.len > 256 { return error('Too many delta operations') }
	json_budget(json2.Any(ops), -4, 2097152)!
	mut seen := encoder.seen.clone()
	mut next := encoder.next
	mut size := encoder.size
	mut previous := ''
	mut out := []json2.Any{}
	for tuple in ops {
		if tuple !is []json2.Any { return error('Expected delta tuple') }
		op := tuple.as_array()
		if op.len < 2 || op[0] !is string { return error('Expected explicit delta path') }
		verb := op[0].str()
		if verb == 'r' {
			if op.len != 2 { return error('Invalid delta replacement') }
			seen.clear()
			next = 0
			size = 0
			previous = ''
			out << json2.Any(op)
			continue
		}
		arity := match verb {
			'd' { 2 }
			's', 'a', 't', 'm' { 3 }
			'p' { 5 }
			else { return error('Expected an uncompressed delta operation') }
		}
		if op.len != arity { return error('Expected explicit delta tuple') }
		path := path_of(op[1])!
		if path.len == 0 && verb !in ['p', 'm'] { return error('Invalid root delta') }
		path_key := encode(op[1])
		mut compact := [json2.Any(verb)]
		if path_key != previous {
			if path_key in seen {
				if seen[path_key] < 0 {
					seen[path_key] = next
					out << json2.Any([json2.Any('#'), json2.Any(next), op[1]])
					next++
				}
				compact << json2.Any(seen[path_key])
			} else {
				size += path_key.len
				if seen.len >= 4096 || size > 2097152 {
					return error('Delta dictionary full. Send a replacement.')
				}
				seen[path_key] = -1
				compact << op[1]
			}
			previous = path_key
		}
		for arg in op[2..] { compact << arg }
		out << json2.Any(compact)
	}
	json_budget(json2.Any(out), -4, 2097152)!
	encoder.seen = seen.move()
	encoder.next = next
	encoder.size = size
	return out
}
