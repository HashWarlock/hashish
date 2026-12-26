module chord

// Native port of Pi packages/chord/src/delta (MIT, see docs/vroom/PI-LICENSE).
// Each page is independently decodable. Operation tuples use Pi's wire grammar.
import hashish.internal.model { encode }
import json2

pub struct Delta {
pub:
	revision int
	ops      []json2.Any
}

fn reserved(s string) bool {
	return s in ['__proto__', 'constructor', 'prototype']
}

fn index_of(value json2.Any) !int {
	if value is string || value is bool || value is json2.Null || value is []json2.Any
		|| value is map[string]json2.Any {
		return error('Expected a nonnegative delta index')
	}
	n := value.f64()
	if n < 0 || n > 2147483647 || n != f64(int(n)) {
		return error('Invalid delta index')
	}
	return int(n)
}

fn path_of(value json2.Any) ![]json2.Any {
	if value !is []json2.Any || value.as_array().len > 65 { return error('Invalid delta path') }
	for seg in value.as_array() {
		if seg is string {
			if reserved(seg) { return error('Unsafe delta path') }
		} else {
			index_of(seg)!
		}
	}
	return value.as_array()
}

// JavaScript string offsets count UTF-16 code units. V strings are UTF-8.
// Reject split surrogate pairs rather than emitting malformed text.
fn truncate(text string, units int) !string {
	mut left := units
	mut i := 0
	for i < text.len && left > 0 {
		c := text[i]
		left -= if c >= 0xf0 { 2 } else { 1 }
		i += if c < 0x80 {
			1
		} else if c < 0xe0 {
			2
		} else if c < 0xf0 {
			3
		} else {
			4
		}
	}
	if left < 0 { return error('Delta splits a surrogate pair') }
	return text[i..]
}

fn edit_leaf(value json2.Any, verb string, args []json2.Any) !json2.Any {
	match verb {
		's' { return args[0] }
		'a', 't' {
			if value !is string { return error('Expected delta text') }
			if verb == 't' { return json2.Any(truncate(value, index_of(args[0])!)!) }
			if args[0] !is string { return error('Invalid delta append') }
			return json2.Any(value + args[0].str())
		}
		'p' {
			if value !is []json2.Any || args[2] !is []json2.Any {
				return error('Invalid delta splice')
			}
			start := int_min(index_of(args[0])!, value.as_array().len)
			count := int_min(index_of(args[1])!, value.as_array().len - start)
			mut result := []json2.Any{}
			for item in value.as_array()[..start] { result << item }
			for item in args[2].as_array() { result << item }
			for item in value.as_array()[start + count..] { result << item }
			return json2.Any(result)
		}
		'm' {
			if value !is []json2.Any || args[0] !is []json2.Any || args[0].as_array().len != value.as_array().len {
				return error('Invalid delta permutation')
			}
			mut seen := []bool{len: value.as_array().len}
			mut result := []json2.Any{cap: value.as_array().len}
			for item in args[0].as_array() {
				i := index_of(item)!
				if i >= value.as_array().len || seen[i] {
					return error('Invalid delta permutation')
				}
				seen[i] = true
				result << value.as_array()[i]
			}
			return json2.Any(result)
		}
		else { return error('Invalid delta action') }
	}
}

fn edit_path(value json2.Any, path []json2.Any, verb string, args []json2.Any, mut budget []int) !json2.Any {
	if budget[0] < 0 { return error('Excessive delta copying') }
	if path.len == 0 {
		if value is []json2.Any { budget[0] -= value.len }
		if value is string { budget[0] -= value.len }
		if budget[0] < 0 { return error('Excessive delta copying') }
		return edit_leaf(value, verb, args)!
	}
	if value is map[string]json2.Any {
		budget[0] -= value.len
		// A numeric -0 selects property "0" in Pi. Keep the string "-0" literal.
		name := if path[0] is string { path[0].str() } else { index_of(path[0])!.str() }
		mut result := value.as_map().clone()
		if path.len == 1 && verb == 'd' {
			result.delete(name)
		} else if path.len == 1 && verb == 's' {
			result[name] = args[0]
		} else {
			item := value[name] or { return error('Missing delta property') }
			result[name] = edit_path(item, path[1..], verb, args, mut budget)!
		}
		return json2.Any(result)
	}
	if value is []json2.Any {
		budget[0] -= value.len
		i := index_of(path[0])!
		mut result := value.clone()
		if i == value.len && path.len == 1 && verb == 's' {
			result << args[0]
		} else if i >= value.len {
			return error('Invalid delta subscript')
		} else if path.len == 1 && verb == 'd' {
			result.delete(i)
		} else {
			result[i] = edit_path(value[i], path[1..], verb, args, mut budget)!
		}
		return json2.Any(result)
	}
	return error('Missing delta container')
}

// Apply one independently encoded Pi wire batch without mutating the base.
// A malformed tuple aborts the entire replay, including earlier edits.
pub fn apply_delta(base json2.Any, ops []json2.Any) !json2.Any {
	mut decoder := DeltaDecoder{}
	return decoder.apply(base, ops)!
}

// Explicit path IDs survive successful batches within one ordered stream.
// Short tuples always refer to an earlier path in this same batch.
pub struct DeltaDecoder {
mut:
	paths map[int][]json2.Any
}

pub fn (mut decoder DeltaDecoder) apply(base json2.Any, ops []json2.Any) !json2.Any {
	if ops.len > 512 { return error('Too many delta operations') }
	json_budget(base, -1, 2097152)!
	json_budget(json2.Any(ops), -4, 2097152)!
	mut value := base
	mut refs := decoder.paths.clone()
	mut previous := []json2.Any{}
	mut known := false
	mut budget := [4194304]
	for tuple in ops {
		if tuple !is []json2.Any { return error('Invalid delta tuple') }
		op := tuple.as_array()
		if op.len < 1 || op[0] !is string { return error('Invalid delta tuple') }
		verb := op[0].str()
		if verb == 'r' {
			if op.len != 2 { return error('Invalid delta replacement') }
			value = op[1]
			refs.clear()
			known = false
			continue
		}
		if verb == '#' {
			if op.len != 3 { return error('Invalid delta path definition') }
			refs[index_of(op[1])!] = path_of(op[2])!.clone()
			if refs.len > 4096 { return error('Delta dictionary full. Request a replacement.') }
			continue
		}
		arity := match verb {
			'd' { 2 }
			's', 'a', 't', 'm' { 3 }
			'p' { 5 }
			else { return error('Unknown delta verb') }
		}
		if op.len == arity {
			if op[1] is []json2.Any {
				previous = path_of(op[1])!
			} else {
				previous = refs[index_of(op[1])!] or { return error('Missing delta path ID') }
			}
			known = true
		} else if op.len != arity - 1 || !known {
			return error('Invalid delta arity or omitted path')
		}
		if previous.len == 0 && verb !in ['p', 'm'] { return error('Invalid root delta') }
		value = edit_path(value, previous, verb, op[op.len - arity + 2..], mut budget)!
	}
	json_budget(value, -1, 2097152)!
	mut left := 2097152
	for _, path in refs {
		left = json_budget(json2.Any(path), 0, left)!
	}
	decoder.paths = refs.move()
	return value
}

struct Diff {
mut:
	ops  []json2.Any
	cost int
}

// Avoid generating many expensive path copies. A replacement always has
// bounded cost and also handles reserved property names without traversing them.
fn (mut d Diff) compare(before json2.Any, after json2.Any, path []json2.Any, cost int) ! {
	if before == after { return }
	if d.ops.len >= 256 || cost > 4194304 - d.cost { return error('Use a base') }
	if before is map[string]json2.Any && after is map[string]json2.Any {
		next := cost + before.len + after.len
		for name, value in after {
			if reserved(name) { return error('Use a base') }
			mut nested := path.clone()
			nested << json2.Any(name)
			if name in before {
				d.compare(before[name]!, value, nested, next)!
			} else {
				if d.ops.len >= 256 || next > 4194304 - d.cost { return error('Use a base') }
				d.ops << json2.Any([json2.Any('s'), json2.Any(nested), value])
				d.cost += next
			}
		}
		for name, _ in before {
			if name in after { continue }
			if reserved(name) || d.ops.len >= 256 || next > 4194304 - d.cost {
				return error('Use a base')
			}
			mut nested := path.clone()
			nested << json2.Any(name)
			d.ops << json2.Any([json2.Any('d'), json2.Any(nested)])
			d.cost += next
		}
		return
	}
	d.cost += cost
	if before is string && after is string {
		d.cost += before.len
		if after.starts_with(before) {
			d.ops << json2.Any([json2.Any('a'), json2.Any(path), json2.Any(after[before.len..])])
			return
		}
		if before.ends_with(after) {
			mut units := 0
			for c in before[..before.len - after.len].bytes() {
				if c >= 0xf0 {
					units += 2
				} else if c < 0x80 || c >= 0xc0 {
					units++
				}
			}
			d.ops << json2.Any([json2.Any('t'), json2.Any(path), json2.Any(units)])
			return
		}
	}
	if before is []json2.Any && after is []json2.Any {
		d.cost += before.len
		mut start := 0
		mut end := 0
		n := int_min(before.len, after.len)
		for start < n && before[start] == after[start] { start++ }
		for end < n - start && before[before.len - end - 1] == after[after.len - end - 1] { end++ }
		d.ops << json2.Any([json2.Any('p'), json2.Any(path), json2.Any(start),
			json2.Any(before.len - start - end), json2.Any(after[start..after.len - end])])
		return
	}
	d.ops << json2.Any([json2.Any('s'), json2.Any(path), after])
}

pub fn difference(previous json2.Any, current json2.Any) []json2.Any {
	base := [json2.Any([json2.Any('r'), current])]
	mut d := Diff{}
	d.compare(previous, current, [], 0) or { return base }
	// Repeated deep paths can be larger than the input document. Bound
	// their combined size before allocating a serialized wire batch.
	json_budget(json2.Any(d.ops), -4, 2097152) or { return base }
	if d.cost > 4194304 || encode(d.ops).len > encode(base).len { return base }
	return d.ops
}

// A projection wraps a live document in {"value":...}. Absence is {}, so
// retiring a null-valued document remains distinguishable from setting null.
fn projection(docs map[string]json2.Any, name string) json2.Any {
	if name !in docs { return json2.Any(map[string]json2.Any{}) }
	return json2.Any({
		'value': docs[name] or { json2.Any(json2.null) }
	})
}

// Start with {} at zero or the wrapped document at since. An empty batch
// advances the cursor past a revision that left this document unchanged.
pub fn watch_delta(root string, scope string, id string, name string, since int, limit int) ![]Delta {
	key(name)!
	changes := watch(root, scope, id, since, limit)!
	mut result := []Delta{cap: changes.len}
	if changes.len == 0 { return result }
	mut previous := projection(select_at(root, scope, id, since, [name])!.docs, name)
	for change in changes {
		if name !in change.put && name !in change.remove {
			result << Delta{ revision: change.revision }
			continue
		}
		current := projection(change.put, name)
		result << Delta{change.revision, difference(previous, current)}
		previous = current
	}
	return result
}
