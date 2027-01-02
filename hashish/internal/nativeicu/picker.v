module nativeicu

import encoding.utf16
import encoding.utf8
import hashish.internal.contracts

// Fold first, then split. Removing marks before lowercasing preserves
// context-sensitive lowercase mappings, including the final Greek sigma.
pub fn picker_text(text string) !string {
	if text.len > 8192 || !utf8.validate_str(text) { return error(invalid) }
	if text == '' { return '' }
	if text.bytes().all(it < 128) {
		mut result := []u8{cap: text.len}
		mut split := false
		for ch in text {
			if ch.is_alnum() {
				if split { result << 32 }
				result << ch
				split = false
			} else {
				split = result.len > 0
			}
		}
		return result.bytestr().to_lower()
	}
	api := bindings()!
	lower := folded_units(api, text)!
	mut folded := []u16{cap: lower.len}
	mut gap := false
	for i := 0; i < lower.len; {
		ch, width := utf16.decode_rune(lower[i..])
		if width == 1 && utf16.is_surrogate(rune(lower[i])) { return error(invalid) }
		if contracts.picker_char(api.category(i32(ch))) == 1 {
			if gap { folded << 32 }
			folded << lower[i..i + width]
			gap = false
		} else {
			gap = folded.len > 0
		}
		i += width
	}
	return utf16.decode_strict(folded)!
}

// Share compares complete names by UTF-16 code unit. Unlike search
// words, punctuation and spacing participate in this ordering.
pub fn folded_name(text string) ![]u16 {
	if text.len > 8192 || !utf8.validate_str(text) { return error(invalid) }
	if text.is_pure_ascii() { return utf16.encode(text.to_lower()) }
	return folded_units(bindings()!, text)!
}

fn folded_units(api Api, text string) ![]u16 {
	picker := picker_bindings()!
	mut code := i32(0)
	normalizer := picker.nfkd(&code)
	if normalizer == 0 || code > 0 { return error(invalid) }
	units := utf16.encode(text)
	// The longest Unicode compatibility decomposition has 18 scalars.
	mut out := []u16{len: 36 * units.len + 1}
	length := picker_normalize(api, normalizer, units, mut out)!
	mut plain := []u16{cap: length}
	for i := 0; i < length; {
		ch, width := utf16.decode_rune(out[i..length])
		if width == 1 && utf16.is_surrogate(rune(out[i])) { return error(invalid) }
		if contracts.picker_char(api.category(i32(ch))) != 2 { plain << out[i..i + width] }
		i += width
	}
	return lowercase(plain)!
}

fn picker_normalize(api Api, normalizer voidptr, units []u16, mut out []u16) !int {
	mut code := i32(0)
	n := api.normalize(normalizer, units.data, i32(units.len), out.data, i32(out.len), &code)
	if !contracts.segment_written(code, n, out.len) { return error(invalid) }
	return n
}

// One collator per batch. These binary keys are for local comparisons
// only. Do not persist them or compare keys from different ICU releases.
pub fn picker_sort_keys(texts []string) ![]string {
	picker := picker_bindings()!
	mut code := i32(0)
	handle := picker.open(c'en_US', &code)
	if handle == 0 { return error(invalid) }
	defer { picker.close(handle) }
	if code > 0 { return error(invalid) }
	mut keys := []string{cap: texts.len}
	for text in texts {
		if text.len > 8192 || !utf8.validate_str(text) { return error(invalid) }
		if text.len == 0 { keys << ''; continue }
		input := utf16.encode(text)
		mut result := []u8{len: input.len * 32 + 32}
		length := picker.key(handle, input.data, i32(input.len), result.data, i32(result.len))
		if length <= 0 || length > result.len || result[length - 1] != 0 { return error(invalid) }
		keys << result[..length - 1].bytestr()
	}
	return keys
}
