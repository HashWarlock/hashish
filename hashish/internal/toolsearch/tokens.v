module toolsearch

import encoding.utf16
import hashish.internal.nativeicu
import strings

// The reference uses JavaScript trim, which counts the BOM as whitespace.
fn trim_space(text string) string {
	if text.is_pure_ascii() { return text.trim('\t\n\v\f\r ') }
	return text.trim('\t\n\v\f\r \u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000\ufeff')
}

// Name matching runs on lowercased UTF-16 units without NFC. Each unit
// outside the identifier alphabet becomes a separate underscore.
fn normalize_name(text string) !string {
	name := trim_space(text)
	mut out := strings.new_builder(name.len)
	if name.is_pure_ascii() {
		for ch in name.to_lower() {
			out.write_u8(if ch == `$` || ch == `_` || ch.is_alnum() { ch } else { `_` })
		}
	} else {
		for ch in nativeicu.lowercase(utf16.encode(name))! {
			if ch < 128 && (ch == `$` || ch == `_` || u8(ch).is_alnum()) {
				out.write_u8(u8(ch))
			} else {
				out.write_u8(`_`)
			}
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

fn push_word(mut words []string, word string) {
	if word in ['a', 'an', 'and', 'are', 'as', 'at', 'be', 'by', 'for', 'from', 'in', 'is', 'it',
		'of', 'on', 'or', 'that', 'the', 'this', 'to', 'with'] {
		return
	}
	words << if word.is_pure_ascii() { stem(word) } else { word }
}

fn identifier_boundary[T](chars T, i int) bool {
	if i == 0 || chars[i] < `A` || chars[i] > `Z` { return false }
	prev := chars[i - 1]
	if (prev >= `a` && prev <= `z`) || (prev >= `0` && prev <= `9`) { return true }
	// HTTPSClient -> HTTPS Client
	return prev >= `A` && prev <= `Z` && i + 1 < chars.len && chars[i + 1] >= `a` && chars[i + 1] <= `z`
}

fn ascii_words(text string) []string {
	mut words := []string{}
	mut start := 0
	for i, ch in text {
		if !ch.is_alnum() {
			if i > start { push_word(mut words, text[start..i].to_lower()) }
			start = i + 1
		} else if identifier_boundary(text, i) {
			push_word(mut words, text[start..i].to_lower())
			start = i
		}
	}
	if start < text.len { push_word(mut words, text[start..].to_lower()) }
	return words
}

// Pi composes before detecting identifier boundaries and lowercases the
// whole result before segmenting. The order matters for contextual casing.
fn tokenize(text string) ![]string {
	if text.is_pure_ascii() { return ascii_words(text) }
	chars := nativeicu.nfc(text)!
	mut separated := []u16{cap: chars.len}
	for i, ch in chars {
		if identifier_boundary(chars, i) { separated << 32 }
		separated << ch
	}
	mut words := []string{}
	for word in nativeicu.words(nativeicu.lowercase(separated)!)! {
		push_word(mut words, word)
	}
	return words
}
