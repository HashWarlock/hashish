module roomsearch

// Port of the plain-text renderer in plugins/search/message-results.tsx.
// Consumers must render each run as text, even if it contains markup.
import encoding.utf16
import encoding.utf8
import hashish.internal.nativeicu
import unicode

pub struct MessageAction {
pub:
	title string
	query string
}

// The command shell decides which row to offer. Looking up a row performs
// no transcript query. A normal command pick enters with a blank field.
pub fn (client SearchClient) message_action(raw string) ?MessageAction {
	if client.commands().len == 0 { return none }
	text, units := command_text(raw) or { return none }
	if units > 200 { return none }
	if text == '' || 'search messages…'.starts_with(text.to_lower()) {
		return MessageAction{'Search messages…', ''}
	}
	return MessageAction{'Search messages for “' + text + '”', text}
}

pub struct MessagePart {
pub:
	text   string
	strong bool
}

struct MessageToken {
	word  string
	start int
	end   int
}

fn message_phrases(raw string) ![][]string {
	query, units := command_text(raw)!
	if units > 200 { return error(search_error) }
	mut phrases := [][]string{}
	chars := query.runes()
	mut start := 0
	for i in 0 .. chars.len + 1 {
		if i < chars.len && chars[i] != 0 && !query_space(chars[i]) { continue }
		if i > start {
			folded := nativeicu.picker_text(chars[start..i].string())!
			if folded != '' { phrases << folded.split(' ') }
		}
		start = i + 1
	}
	return phrases
}

fn excerpt_letter(c rune) bool {
	if !history_word(c) || c == `_` { return false }
	return unicode.category(c) !in [unicode.cat_mn, unicode.cat_mc, unicode.cat_me]
}

pub fn (hit SearchHit) label() string {
	title := if hit.title == '' { 'Session' } else { hit.title }
	path := hit.path.filter(it != '').join(' / ')
	return if path == '' { title } else { title + ' · ' + path }
}

// The renderer can request a shorter lead-in after measuring the first
// match. Repeating with clipped=false always restores the original text.
pub fn (hit SearchHit) excerpt(raw string, clipped bool) ![]MessagePart {
	if hit.snippet.len > 8192 || !utf8.validate_str(hit.snippet) { return error(search_error) }
	phrases := message_phrases(raw)!
	chars := hit.snippet.runes()
	mut tokens := []MessageToken{}
	mut i := 0
	for i < chars.len {
		if !excerpt_letter(chars[i]) {
			i++
			continue
		}
		start := i
		i++
		for i < chars.len && chars[i] != `_` && history_word(chars[i]) { i++ }
		word := utf16.decode_strict(nativeicu.folded_name(chars[start..i].string())!)!
		tokens << MessageToken{word, start, i}
	}
	mut starts := []int{}
	mut ends := []int{}
	for at, token in tokens {
		for phrase in phrases {
			if at + phrase.len > tokens.len { continue }
			mut matched := true
			for j, word in phrase {
				if tokens[at + j].word != word {
					matched = false
					break
				}
			}
			if !matched { continue }
			end := tokens[at + phrase.len - 1].end
			if ends.len > 0 && token.start < ends.last() {
				ends[ends.len - 1] = int_max(end, ends.last())
			} else {
				starts << token.start
				ends << end
			}
		}
	}
	mut result := []MessagePart{}
	mut cursor := 0
	for j, start in starts {
		if start > cursor {
			before := if clipped && cursor == 0 {
				'…\u00a0'
			} else {
				chars[cursor..start].string()
			}
			result << MessagePart{before, false}
		}
		result << MessagePart{chars[start..ends[j]].string(), true}
		cursor = ends[j]
	}
	if cursor < chars.len { result << MessagePart{chars[cursor..].string(), false} }
	return result
}
