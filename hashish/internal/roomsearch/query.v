module roomsearch

import strings
import unicode

// ECMAScript \s includes the BOM and excludes NEXT LINE.
fn query_space(c rune) bool {
	if c < 0x80 { return c == 0x20 || (c >= 9 && c <= 13) }
	return c == 0xfeff || (c != 0x85 && unicode.is_space(c))
}

// Each non-space term is a literal FTS5 phrase. A NUL would terminate the
// SQLite string and must break the phrase before quoting.
fn message_match(query string) string {
	mut out := strings.new_builder(query.len)
	mut active := false
	for c in query.runes() {
		if c == 0 || query_space(c) {
			if active { out.write_u8(`"`) }
			active = false
			continue
		}
		if !active {
			if out.len > 0 { out.write_string(' AND ') }
			out.write_u8(`"`)
			active = true
		}
		if c == `"` { out.write_u8(`"`) }
		out.write_rune(c)
	}
	if active { out.write_u8(`"`) }
	return out.str()
}

fn history_word(c rune) bool {
	if c < 0x80 {
		return c == `_` || (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || (c >= `0` && c <= `9`)
	}
	category := unicode.category(c)
	if category != unicode.cat_cn {
		return category in [unicode.cat_lu, unicode.cat_ll, unicode.cat_lt, unicode.cat_lm,
			unicode.cat_lo, unicode.cat_mn, unicode.cat_mc, unicode.cat_me, unicode.cat_nd,
			unicode.cat_nl, unicode.cat_no]
	}
	// Additional Letter, Mark and Number ranges in Node's Unicode 17 over
	// pinned V's Unicode 16 tables. The fixture checks every scalar value.
	return match c {
		0x88f, 0xc5c, 0xcdc, 0x1acf...0x1add, 0x1ae0...0x1aeb, 0xa7ce...0xa7cf,
		0xa7d2, 0xa7d4, 0xa7f1, 0x10940...0x10959, 0x10ec5...0x10ec7, 0x10efa...0x10efb,
		0x11b60...0x11b67, 0x11db0...0x11ddb, 0x11de0...0x11de9, 0x16ea0...0x16eb8,
		0x16ebb...0x16ed3, 0x16ff2...0x16ff6, 0x187f8...0x187ff, 0x18d09...0x18d1e,
		0x18d80...0x18df2, 0x1e6c0...0x1e6de, 0x1e6e0...0x1e6f5, 0x1e6fe...0x1e6ff,
		0x2b73a...0x2b73f, 0x2cea2...0x2cead, 0x323b0...0x33479 {
			true
		}
		else { false }
	}
}

// Join word runs inside one phrase. Punctuation cannot introduce FTS
// operators. The only operator after a phrase is a bare term's final '*'.
fn history_phrase(mut out strings.Builder, term []rune, prefix bool) {
	mut started := false
	mut gap := false
	for c in term {
		if !history_word(c) {
			gap = started
			continue
		}
		if !started {
			if out.len > 0 { out.write_string(' AND ') }
			out.write_u8(`"`)
			started = true
		}
		if gap { out.write_u8(` `) }
		gap = false
		out.write_rune(c)
	}
	if !started { return }
	out.write_u8(`"`)
	if prefix { out.write_u8(`*`) }
}

fn history_match(query string) string {
	chars := query.runes()
	mut out := strings.new_builder(query.len)
	mut i := 0
	for i < chars.len {
		if query_space(chars[i]) {
			i++
			continue
		}
		// Only recognize a quoted phrase at a token boundary and with a
		// closing quote. Otherwise consume the entire non-space token.
		if chars[i] == `"` {
			mut end := i + 1
			for end < chars.len && chars[end] != `"` { end++ }
			if end < chars.len {
				history_phrase(mut out, chars[i + 1..end], false)
				i = end + 1
				continue
			}
		}
		start := i
		for i < chars.len && !query_space(chars[i]) { i++ }
		prefix := chars[i - 1] == `*`
		end := if prefix { i - 1 } else { i }
		history_phrase(mut out, chars[start..end], prefix)
	}
	return out.str()
}
