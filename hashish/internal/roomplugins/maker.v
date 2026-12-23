module roomplugins

import encoding.utf8
import unicode

struct Maker {
	name     string
	declined bool
}

// Node 24 Unicode 17 identifier classes used in both WORD and CALL_IN_TEXT.
// 2 starts or continues a word, 1 only continues, and 0 does neither.
// Include Other_ID_Start and Other_ID_Continue plus additions to V's
// Unicode 16 tables. U+2E2F has Pattern_Syntax despite its Lm category.
fn maker_identifier(c rune) u8 {
	if c < 0x80 {
		if c in [`_`, `$`] || (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) { return 2 }
		return if c >= `0` && c <= `9` { u8(1) } else { u8(0) }
	}
	match c {
		0x2e2f { return 0 }
		0x88f, 0xc5c, 0xcdc, 0x1885...0x1886, 0x2118, 0x212e, 0x309b...0x309c,
		0xa7ce...0xa7cf, 0xa7d2, 0xa7d4, 0xa7f1, 0x10940...0x10959, 0x10ec5...0x10ec7,
		0x11db0...0x11ddb, 0x16ea0...0x16eb8, 0x16ebb...0x16ed3, 0x16ff2...0x16ff6,
		0x187f8...0x187ff, 0x18d09...0x18d1e, 0x18d80...0x18df2, 0x1e6c0...0x1e6de,
		0x1e6e0...0x1e6e2, 0x1e6e4...0x1e6e5, 0x1e6e7...0x1e6ed, 0x1e6f0...0x1e6f4,
		0x1e6fe...0x1e6ff, 0x2b73a...0x2b73f, 0x2cea2...0x2cead, 0x323b0...0x33479 {
			return 2
		}
		0xb7, 0x387, 0x1369...0x1371, 0x19da, 0x1acf...0x1add, 0x1ae0...0x1aeb,
		0x200c...0x200d, 0x30fb, 0xff65, 0x10efa...0x10efb, 0x11b60...0x11b67,
		0x11de0...0x11de9, 0x1e6e3, 0x1e6e6, 0x1e6ee...0x1e6ef, 0x1e6f5 {
			return 1
		}
		else {}
	}
	category := unicode.category(c)
	if category in [unicode.cat_lu, unicode.cat_ll, unicode.cat_lt, unicode.cat_lm, unicode.cat_lo,
		unicode.cat_nl] {
		return 2
	}
	if category in [unicode.cat_mn, unicode.cat_mc, unicode.cat_nd, unicode.cat_pc] { return 1 }
	return 0
}

// The reference declines a call even inside a string or template, except
// when "plugin" is the suffix of a longer identifier.
fn call_in_literal(source []rune) bool {
	for i, c in source {
		if c != `p` || i + 6 >= source.len || (i > 0 && maker_identifier(source[i - 1]) != 0)
			|| source[i..i + 6] != [`p`, `l`, `u`, `g`, `i`, `n`] {
			continue
		}
		mut next := i + 6
		for next < source.len && plugin_space(source[next]) { next++ }
		if next < source.len && source[next] in [`(`, `<`] { return true }
	}
	return false
}

fn maker_literal_end(source []rune, start int) ?int {
	quote := source[start]
	mut i := start + 1
	for i < source.len {
		c := source[i]
		if c == `\\` {
			i += 2
			continue
		}
		if c == quote { return i + 1 }
		if c in [`\n`, `\r`] && quote != 0x60 { return none }
		i++
	}
	return none
}

enum MakerKind {
	word
	literal
	mark
}

struct MakerToken {
	kind MakerKind
	text string
}

// Read source tokens only. A slash outside comments or literals could be
// a regular expression, and template substitutions could contain code.
// Neither can be judged safely with this limited grammar.
fn maker_tokens(source []rune) ?[]MakerToken {
	mut tokens := []MakerToken{}
	mut i := 0
	for i < source.len {
		c := source[i]
		if plugin_space(c) {
			i++
			continue
		}
		if c == `/` {
			if i + 1 >= source.len { return none }
			kind := source[i + 1]
			i += 2
			if kind == `/` {
				for i < source.len && source[i] !in [`\r`, `\n`, 0x2028, 0x2029] { i++ }
			} else if kind == `*` {
				for i + 1 < source.len && !(source[i] == `*` && source[i + 1] == `/`) { i++ }
				if i + 1 >= source.len { return none }
				i += 2
			} else {
				return none
			}
			continue
		}
		if c in [`"`, `'`, 0x60] {
			end := maker_literal_end(source, i)?
			literal := source[i..end].string()
			if call_in_literal(source[i..end]) || (c == 0x60 && literal.contains(r'${')) {
				return none
			}
			tokens << MakerToken{ kind: .literal, text: literal }
			i = end
			continue
		}
		if maker_identifier(c) == 2 {
			start := i
			i++
			for i < source.len && maker_identifier(source[i]) != 0 { i++ }
			tokens << MakerToken{ kind: .word, text: source[start..i].string() }
			continue
		}
		tokens << MakerToken{ kind: .mark, text: c.str() }
		i++
	}
	return tokens
}

// Keep literal quotes on tokens so words, marks and strings never compare
// equal. Extracting the declared literal and validating names are separate.
fn declared_name(tokens []MakerToken, at int) ?string {
	if at + 7 >= tokens.len || tokens[at].text != 'export' || tokens[at + 1].text != 'const'
		|| tokens[at + 2].kind != .word || tokens[at + 3].text != '='
		|| tokens[at + 4].text != 'plugin' || tokens[at + 5].text != '('
		|| tokens[at + 6].kind != .literal {
		return none
	}
	close := if tokens[at + 7].text == ',' { at + 8 } else { at + 7 }
	if close >= tokens.len || tokens[close].text != ')' { return none }
	name := tokens[at + 6].text
	if name.len <= 2 || name[0] != `"` || name.contains('\\') { return none }
	return name[1..name.len - 1]
}

fn maker_name(text string) Maker {
	declined := Maker{ declined: true }
	if text.len > plugin_file_bytes || !utf8.validate_str(text) { return declined }
	tokens := maker_tokens(text.runes()) or { return declined }
	mut calls := 0
	mut name := ''
	for i, token in tokens {
		if token.text == 'plugin' && i + 1 < tokens.len && tokens[i + 1].text in ['(', '<'] {
			calls++
			if calls > 1 { return declined }
		}
		if candidate := declared_name(tokens, i) {
			if name != '' { return declined }
			name = candidate
		}
	}
	if name == '' { return declined }
	return Maker{ name: name }
}
