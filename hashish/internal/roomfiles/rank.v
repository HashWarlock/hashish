module roomfiles

// Pi plugins/mentions/rank.ts. Keep punctuation when scoring the whole
// string. Test word prefixes on letter and number runs after folding.
import encoding.utf16
import encoding.utf8
import hashish.internal.nativeicu
import unicode

struct PreparedLabel {
	folded string
	words  []string
}

fn prepare_label(text string) !PreparedLabel {
	units := nativeicu.folded_name(text) or { return error(unavailable) }
	folded := utf16.decode_strict(units) or { return error(unavailable) }
	pieces := nativeicu.picker_text(text) or { return error(unavailable) }
	return PreparedLabel{folded, if pieces == '' { []string{} } else { pieces.split(' ') }}
}

fn mention_space(c rune) bool {
	if c < 0x80 { return c == 0x20 || (c >= 9 && c <= 13) }
	return c == 0xfeff || (c != 0x85 && unicode.is_space(c))
}

fn mention_query(query string) !PreparedLabel {
	if query.len > 8192 || !utf8.validate_str(query) { return error(unavailable) }
	chars := query.runes()
	mut first := 0
	mut last := chars.len
	for first < last && mention_space(chars[first]) { first++ }
	for last > first && mention_space(chars[last - 1]) { last-- }
	return prepare_label(chars[first..last].string())!
}

fn starts_words(wanted []string, own []string) bool {
	if wanted.len == 0 { return false }
	for word in wanted {
		if !own.any(it.starts_with(word)) { return false }
	}
	return true
}

// Match complete scalars. Both the pattern and the matched span are
// measured in UTF-16 units, including any intervening non-BMP characters.
fn in_order(wanted string, own string) int {
	mut from := 0
	mut first := -1
	for ch in wanted.runes() {
		token := ch.str()
		at := own.index_after(token, from) or { return 0 }
		if first < 0 { first = at }
		from = at + token.len
	}
	if first < 0 { return 0 }
	span := utf16.encode(own[first..from]).len
	points := (20 * utf16.encode(wanted).len + span / 2) / span
	return if points < 1 { 1 } else { points }
}

fn (q PreparedLabel) rank(label PreparedLabel) int {
	if q.folded == '' { return 1 }
	if q.folded.contains('/') && !label.folded.contains('/') { return 0 }
	if label.folded == q.folded { return 100 }
	if label.folded.starts_with(q.folded) { return 80 }
	if starts_words(q.words, label.words) { return 60 }
	if label.folded.contains(q.folded) { return 50 }
	return in_order(q.folded, label.folded)
}

pub fn mention_score(query string, label string) !int {
	q := mention_query(query)!
	return q.rank(prepare_label(label)!)
}

pub struct MentionRank {
pub:
	label string
	score int
}

struct RankedLabel {
	index int
	score int
	key   string
}

fn compare_mentions(a &RankedLabel, b &RankedLabel) int {
	if a.score != b.score { return if a.score > b.score { -1 } else { 1 } }
	if a.key != b.key { return if a.key < b.key { -1 } else { 1 } }
	return a.index - b.index
}

// A source can return the indices of its best twenty approved rows.
// File results have their own code-unit order and dotted-name priority.
pub fn top_mentions(rows []MentionRank) ![]int {
	if rows.len > 20000 { return error(unavailable) }
	keys := nativeicu.picker_sort_keys(rows.map(it.label)) or { return error(unavailable) }
	mut ranked := []RankedLabel{cap: rows.len}
	for i, row in rows {
		ranked << RankedLabel{i, row.score, keys[i]}
	}
	ranked.sort_with_compare(compare_mentions)
	return ranked[..int_min(20, ranked.len)].map(it.index)
}
