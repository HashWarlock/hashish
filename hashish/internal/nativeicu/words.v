module nativeicu

import encoding.utf16
import hashish.internal.contracts

const invalid = 'Invalid Unicode tool search result'

fn transform(units []u16, compose bool) ![]u16 {
	if units.len == 0 { return []u16{} }
	capacity := contracts.segment_capacity(units.len)
	if capacity == 0 { return error(invalid) }
	api := bindings()!
	mut out := []u16{len: capacity}
	mut code := i32(0)
	mut length := i32(0)
	if compose {
		normalizer := api.nfc(&code)
		if normalizer == 0 || code > 0 { return error(invalid) }
		length = api.normalize(normalizer, units.data, i32(units.len), out.data, i32(out.len), &code)
	} else {
		length = api.lower(out.data, i32(out.len), units.data, i32(units.len), c'', &code)
	}
	if !contracts.segment_written(code, length, capacity) { return error(invalid) }
	return out[..length]
}

// Both transformations use explicit lengths so embedded zeroes are retained.
pub fn nfc(text string) ![]u16 {
	return transform(utf16.encode(text), true)
}

pub fn lowercase(units []u16) ![]u16 {
	return transform(units, false)
}

// Replace runs outside letter, mark and number categories with a space.
fn letters(api Api, units []u16) ![]u16 {
	mut result := []u16{cap: units.len}
	for i := 0; i < units.len; {
		ch, width := utf16.decode_rune(units[i..])
		if width == 1 && utf16.is_surrogate(rune(units[i])) { return error(invalid) }
		if contracts.segment_category(api.category(i32(ch))) {
			result << units[i..i + width]
		} else if result.len == 0 || result.last() != 32 {
			result << 32
		}
		i += width
	}
	return result
}

// Pin the default locale of the reference comparison. A single malformed
// span aborts the whole result, including words already observed.
pub fn words(units []u16) ![]string {
	if units.len == 0 { return []string{} }
	if units.len > 1572864 { return error(invalid) }
	api := bindings()!
	text := letters(api, units)!
	mut code := i32(0)
	iterator := api.open(1, c'en_US', text.data, i32(text.len), &code)
	if iterator == 0 { return error(invalid) }
	defer { api.close(iterator) }
	if code > 0 { return error(invalid) }
	mut result := []string{}
	mut start := 0
	for {
		end := api.next(iterator)
		status := if end < 0 { 0 } else { api.status(iterator) }
		split := end > 0 && end < text.len && text[end] >= 0xdc00 && text[end] <= 0xdfff
		match contracts.segment_step(start, end, text.len, status, split) {
			0 { return result }
			1 {}
			2 { result << utf16.decode_strict(text[start..end])! }
			else { return error(invalid) }
		}
		start = end
	}
	return result
}
