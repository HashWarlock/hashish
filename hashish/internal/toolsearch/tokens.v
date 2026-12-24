module toolsearch

import strings
import unicode

// The reference uses JavaScript trim, which counts the BOM as whitespace.
fn trim_space(text string) string {
	if text.is_pure_ascii() { return text.trim('\t\n\v\f\r ') }
	return text.trim('\t\n\v\f\r \u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000\ufeff')
}

fn normalize_name(text string) string {
	name := trim_space(text)
	mut out := strings.new_builder(name.len)
	for ch in name.to_lower().runes() {
		if ch == `$` || ch == `_` || (ch >= `a` && ch <= `z`) || (ch >= `0` && ch <= `9`) {
			out.write_u8(u8(ch))
		} else {
			out.write_u8(`_`)
			// The name pattern consumes one UTF-16 code unit at a time.
			if ch > 0xffff { out.write_u8(`_`) }
		}
	}
	return out.str()
}

fn stem(word string) string {
	if word.len > 4 {
		if word.ends_with('ies') { return word[..word.len - 3] + 'y' }
		if word.ends_with('ches') || word.ends_with('shes') || word.ends_with('sses')
			|| word.ends_with('xes') || word.ends_with('zes') {
			return word[..word.len - 2]
		}
	}
	if word.len > 3 && word.ends_with('s') && !word.ends_with('ss') {
		return word[..word.len - 1]
	}
	return word
}

fn push_word(mut words []string, term []rune) {
	if term.len == 0 { return }
	word := term.string()
	if word in ['a', 'an', 'and', 'are', 'as', 'at', 'be', 'by', 'for', 'from', 'in', 'is', 'it',
		'of', 'on', 'or', 'that', 'the', 'this', 'to', 'with'] {
		return
	}
	words << if word.is_pure_ascii() { stem(word) } else { word }
}

// Split on script boundaries for languages commonly written without spaces.
// Within such a run the ranker also tests for the supplied query terms.
// This is deterministic across hosts and does not use an ICU dictionary.
fn script(c rune) int {
	return match c {
		0x3400...0x4dbf, 0x4e00...0x9fff, 0xf900...0xfaff, 0x20000...0x3347f { 1 }
		0x3040...0x309f { 2 }
		0x30a0...0x30ff, 0x31f0...0x31ff, 0xff66...0xff9f { 3 }
		0x0e00...0x0e7f { 4 }
		0x0e80...0x0eff { 5 }
		0x1780...0x17ff { 6 }
		0x1000...0x109f { 7 }
		else { 0 }
	}
}

fn identifier_boundary(chars []rune, i int) bool {
	if i == 0 || chars[i] < `A` || chars[i] > `Z` { return false }
	prev := chars[i - 1]
	if (prev >= `a` && prev <= `z`) || (prev >= `0` && prev <= `9`) { return true }
	// HTTPSClient -> HTTPS Client
	return prev >= `A` && prev <= `Z` && i + 1 < chars.len && chars[i + 1] >= `a` && chars[i + 1] <= `z`
}

fn tokenize(text string) []string {
	mut words := []string{}
	mut term := []rune{cap: 24}
	mut prev_script := 0
	chars := text.runes()
	for i, c in chars {
		ascii := c < 0x80
		mark := !ascii && unicode.is_mark(c)
		valid := if ascii {
			u8(c).is_alnum()
		} else {
			mark || unicode.is_letter(c) || unicode.is_number(c)
		}
		next_script := if ascii {
			0
		} else if mark {
			prev_script
		} else {
			script(c)
		}
		if term.len > 0 && (!valid || next_script != prev_script || identifier_boundary(chars, i)) {
			push_word(mut words, term)
			term.clear()
		}
		prev_script = next_script
		if !valid || (mark && term.len == 0) { continue }
		if ascii {
			term << if c >= `A` && c <= `Z` { c + 32 } else { c }
			continue
		}
		lower := unicode.to_lower(c)
		if term.len > 0 {
			composed := compose(term.last(), lower)
			if composed != 0 {
				term[term.len - 1] = composed
				continue
			}
		}
		term << lower
		if c == 0x130 { term << rune(0x307) }
	}
	push_word(mut words, term)
	return words
}
