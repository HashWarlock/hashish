module roombridge

import hashish.internal.chord
import json2

// The JS bridge counts a lone UTF-16 surrogate as one character. In
// display titles only, replace each unpaired escape with U+FFFD before
// strict UTF-8 decoding. Never repair a key, identifier or URL.
fn surrogate(raw string, i int) int {
	if i + 6 > raw.len || raw[i] != `\\` || raw[i + 1] != `u` || raw[i + 2] !in [`d`, `D`]
		|| !raw[i + 4].is_hex_digit() || !raw[i + 5].is_hex_digit() {
		return 0
	}
	if raw[i + 3] in [`8`, `9`, `a`, `A`, `b`, `B`] { return 1 }
	if raw[i + 3] in [`c`, `C`, `d`, `D`, `e`, `E`, `f`, `F`] { return 2 }
	return 0
}

fn display_titles(raw string) string {
	mut out := raw.bytes()
	mut quoted := false
	mut title := false
	mut next := false
	mut start := 0
	for i := 0; i < raw.len; i++ {
		if !quoted {
			if raw[i] == `"` {
				quoted = true
				title = next
				next = false
				start = i
			} else if !raw[i].is_space() && raw[i] != `:` {
				next = false
			}
		} else if raw[i] == `\\` {
			kind := if title { surrogate(raw, i) } else { 0 }
			if kind == 1 && surrogate(raw, i + 6) == 2 {
				i += 11
			} else if kind != 0 {
				copy(mut out[i + 2..i + 6], 'fffd'.bytes())
				i += 5
			} else {
				i++
			}
		} else if raw[i] == `"` {
			quoted = false
			next = raw[start..i + 1] == '"title"'
		}
	}
	return out.bytestr()
}

fn decode(raw string) !json2.Any {
	if raw.len > 524288 { return error(unavailable) }
	return chord.read_link_json(raw.bytes()) or {
		if !raw.contains('"title"') { return error(unavailable) }
		return chord.read_link_json(display_titles(raw).bytes())!
	}
}
