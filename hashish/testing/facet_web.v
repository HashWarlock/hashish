module testing

import encoding.leb128
import hashish.internal.contracts
import time

// A snapshot for a trusted test adapter. The browser must still validate
// the entire WebAssembly module. Never instantiate with any host imports.
pub struct WebFacet {
pub:
	name    string
	digest  string
	exports []string
	bytes   []u8
}

struct WebImage {
	request BuildRequest
	digest  string
	matched int
	bytes   []u8
}

// Inspect the capability boundary of the pinned V backend. This is not
// a WebAssembly interpreter. Do not read outside the current section.
struct WebReader {
	data []u8
mut:
	pos int
}

fn (mut r WebReader) take(n int) ![]u8 {
	end := contracts.fixture_web_end(r.pos, n, r.data.len)
	if end < 0 { return error(unavailable) }
	begin := r.pos
	r.pos = end
	return r.data[begin..end]
}

fn (mut r WebReader) byte_value() !u8 {
	bytes := r.take(1)!
	return bytes[0]
}

fn (mut r WebReader) size() !int {
	number, width := leb128.decode_u32(r.data[r.pos..])
	if width <= 0 || number > 1048576 { return error(unavailable) }
	r.take(width)!
	return int(number)
}

fn (mut r WebReader) field() ![]u8 {
	size := r.size()!
	return r.take(size)!
}

fn web_exports(data []u8, members []string) !int {
	mut r := WebReader{ data: data }
	mut seen := map[string]bool{}
	count := r.size()!
	if count != members.len + 4 || count > 36 { return error(unavailable) }
	mut matched := 0
	for _ in 0 .. count {
		name := r.field()!.bytestr()
		kind := r.byte_value()!
		index := r.size()!
		if name in seen { return error(unavailable) }
		seen[name] = true
		if name == 'memory' {
			if kind != 2 || index != 0 { return error(unavailable) }
			continue
		}
		if kind != 0 { return error(unavailable) }
		if name in ['__v_alloc', 'main', '_start'] { continue }
		if name !in members { return error(unavailable) }
		matched++
	}
	if r.pos != data.len || matched != members.len { return error(unavailable) }
	return matched
}

fn inspect_web(data []u8, members []string) !int {
	mut r := WebReader{ data: data }
	if r.take(8)! != [u8(0), 97, 115, 109, 1, 0, 0, 0] { return error(unavailable) }
	mut sections := map[int]bool{}
	mut total := 0
	mut matched := 0
	for r.pos < r.data.len {
		id := int(r.byte_value()!)
		if !contracts.fixture_web_section(id, total, id in sections) { return error(unavailable) }
		total++
		sections[id] = true
		body := r.field()!
		if id == 7 { matched = web_exports(body, members)! }
	}
	for required in [1, 3, 5, 7, 10] {
		if required !in sections { return error(unavailable) }
	}
	if matched == 0 { return error(unavailable) }
	return matched
}

fn web_plugin(request BuildRequest, data []u8, digest string, check fn () bool) !Plugin {
	matched := inspect_web(data, request.members)!
	return Plugin{
		name:     request.input.name
		approved: check
		web:      WebImage{request, digest, matched, data}
	}
}

// Recheck the delivery grant and checkout after the last callback, even
// for a hit in the process cache. Never expose mutable cache storage.
pub fn (l FacetLoader) web_facet(folder string) !WebFacet {
	mut s := l.state
	for input in s.inspect()! {
		if input.kind != 'web' || input.folder != folder { continue }
		plugin := s.resolve(input, false)!
		image := plugin.web or { return error(unavailable) }
		deadline := image.request.deadline('web', image.digest, '', '', Actor{})
		current := input == image.request.input && input in s.inspect()!
		if !contracts.fixture_web_release(current, deadline > time.now().unix(), image.request.members.len,
			image.matched, image.bytes.len) {
			return error(unavailable)
		}
		return WebFacet{
			name:    input.name
			digest:  image.digest
			exports: image.request.members.clone()
			bytes:   image.bytes.clone()
		}
	}
	return error(unavailable)
}
