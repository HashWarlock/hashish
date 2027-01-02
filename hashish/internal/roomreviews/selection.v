module roomreviews

// Pinned Roam markdown-documents/source-range.ts. See docs/vroom/PI-LICENSE.
// DOM selection is a browser capability. Mapping those visible words back
// into the authenticated document and choosing the fallback happen here.
import encoding.utf16
import encoding.utf8

pub struct Selection {
pub:
	start    int
	end      int
	selected string
	exact    bool
}

fn space(c u16) bool {
	return c in 9 .. 14 || c in 0x2000 .. 0x200b || c in [32, 160, 0x1680, 0x2028, 0x2029, 0x202f,
		0x205f, 0x3000, 0xfeff]
}

fn spaced(text string, trim bool) []u16 {
	mut out := []u16{}
	for c in utf16.encode(text) {
		if !space(c) {
			out << c
		} else if (out.len == 0 && !trim) || (out.len > 0 && out.last() != 32) {
			out << u16(32)
		}
	}
	if trim && out.len > 0 && out.last() == 32 { out.delete_last() }
	return out
}

fn markup(c u16) bool {
	return c in [42, 95, 96, 126, 91, 93, 92, 60, 62]
}

fn number_end(src []u16, from int) int {
	mut i := from
	for i < src.len && i - from < 9 && src[i] in 48 .. 58 { i++ }
	if i > from && i < src.len && src[i] in [46, 41] { return i + 1 }
	return from
}

fn hide_line(src []u16, start int, stop int, mut hidden []bool) {
	mut i := start
	for i < stop && src[i] == 32 { i++ }
	if i == stop { return }
	if i - start <= 3 {
		if src[i] in [96, 126] {
			mut j := i
			for j < stop && src[j] == src[i] { j++ }
			if j - i >= 3 {
				for k in j .. stop { hidden[k] = true }
				return
			}
		}
		if src[i] == 91 {
			mut j := i + 1
			for j < stop && src[j] != 93 { j++ }
			if j > i + 1 && j + 1 < stop && src[j + 1] == 58 {
				for k in start .. stop { hidden[k] = true }
				return
			}
		}
	}
	for i < stop && space(src[i]) { i++ }
	if i >= stop { return }
	last := if src[i] in [45, 43, 42] { i + 1 } else { number_end(src, i) }
	if last > i && last < stop && space(src[last]) {
		for k in start .. last + 1 { hidden[k] = true }
	}
}

// Build the mask backwards in linear time. Skip nested link destinations,
// image alt text, fence metadata and markers as possible match starts.
fn hidden_positions(src []u16) []bool {
	mut hidden := []bool{len: src.len}
	mut starts := []int{len: src.len + 1}
	mut closes := []int{}
	mut bracket := -1
	mut until := src.len
	for j := src.len - 1; j >= 0; j-- {
		c := src[j]
		if c == 10 {
			hide_line(src, j + 1, until, mut hidden)
			until = j
			bracket = -1
			closes.clear()
		} else if c == 41 {
			closes << j
		} else if c == 40 && closes.len > 0 {
			close := closes.pop()
			if j > 0 && src[j - 1] == 93 {
				starts[j]++
				starts[close + 1]--
			}
		} else if c == 93 {
			bracket = j
		} else if c == 91 && j > 0 && src[j - 1] == 33 && bracket > j {
			starts[j + 1]++
			starts[bracket]--
		}
	}
	hide_line(src, 0, until, mut hidden)
	mut depth := 0
	for i in 0 .. src.len {
		depth += starts[i]
		if depth > 0 { hidden[i] = true }
	}
	return hidden
}

struct Search {
	src   []u16
	words []u16
mut:
	steps int
}

fn (mut s Search) match_at(start int) int {
	mut pos := start
	for want in s.words {
		if want == 32 {
			from := pos
			mut line := pos > 0 && s.src[pos - 1] == 10
			for pos < s.src.len {
				s.steps++
				c := s.src[pos]
				if space(c) || markup(c) || c in [45, 43, 35, 124] {
					if c == 10 { line = true }
					pos++
					continue
				}
				if !line { break }
				n := number_end(s.src, pos)
				if n == pos { break }
				pos = n
				line = false
			}
			if pos == from { return -1 }
			continue
		}
		for pos < s.src.len && s.src[pos] != want && markup(s.src[pos]) {
			pos++
			s.steps++
		}
		s.steps++
		if pos >= s.src.len || s.src[pos] != want { return -1 }
		pos++
	}
	return pos
}

fn words_in(src []u16, words []u16, occurrence int) (int, int) {
	start, end, _ := find_words(src, words, occurrence, -1)
	return start, end
}

// Search by ordinal for a selection, or by source position when
// projecting a known anchor back into the reader's text.
fn find_words(src []u16, words []u16, occurrence int, at int) (int, int, int) {
	if src.len > 20000 || words.len == 0 || words.len > src.len { return -1, -1, -1 }
	hidden := hidden_positions(src)
	mut search := Search{ src: src, words: words }
	mut seen := 0
	for i, c in src {
		if at >= 0 && i > at { break }
		search.steps++
		if hidden[i] || c != words[0] { continue }
		end := search.match_at(i)
		if search.steps > 2000000 { break }
		if end >= 0 {
			if (at == -1 && seen == occurrence) || i == at { return i, end, seen }
			seen++
		}
	}
	return -1, -1, -1
}

// Count overlapping occurrences in the rendered prefix with a prefix
// table, so a repeated letter cannot force an unbounded rescan.
fn count_before(text []u16, words []u16, before int) int {
	return rendered_match(text, words, before, -1)
}

fn rendered_match(text []u16, words []u16, before int, occurrence int) int {
	if words.len == 0 || text.len == 0 { return if occurrence < 0 { 0 } else { -1 } }
	mut table := []int{len: words.len}
	mut k := 0
	for i in 1 .. words.len {
		for k > 0 && words[i] != words[k] { k = table[k - 1] }
		if words[i] == words[k] { k++ }
		table[i] = k
	}
	k = 0
	mut count := 0
	for i, c in text {
		for k > 0 && words[k] != c { k = table[k - 1] }
		if words[k] == c { k++ }
		if k == words.len {
			if i + 1 - k >= before { break }
			if count == occurrence { return i + 1 - k }
			count++
			k = table[k - 1]
		}
	}
	return if occurrence < 0 { count } else { -1 }
}

fn cut_words(words []u16, maximum int) string {
	mut stop := int_min(words.len, maximum)
	if !boundary(words, stop) { stop-- }
	return utf16.decode(words[..stop])
}

pub fn (w Editor) selection(revision int, start int, end int, selected string, before string, through string) !Selection {
	return w.select_words(revision, start, end, selected, before, through, false)
}

// The renderer indexes the LF-normalized text. A stored comment always
// uses the original live coordinates, including both halves of CRLF.
pub fn (w Editor) rendered_selection(revision int, start int, end int, selected string,
	before string, through string) !Selection {
	return w.select_words(revision, start, end, selected, before, through, true)
}

fn (w Editor) select_words(revision int, start int, end int, selected string, before string,
	through string, rendered bool) !Selection {
	for s in [selected, before, through] {
		if s.len > 6291456 || !utf8.validate_str(s) || s.contains_u8(0) { return error(refused) }
	}
	mut db, t := w.begin('select')!
	defer { db.close() }
	p := page(db)!
	projected := if rendered { line_map(p.body) } else { LineMap{markdown: p.body} }
	src := utf16.encode(projected.markdown)
	if revision != p.rev || end <= start || !boundary(src, start) || !boundary(src, end) {
		return error(conflict)
	}
	words := spaced(selected, true)
	if words.len == 0 { return error(refused) }
	label := cut_words(words, 2000)
	occurrence := count_before(spaced(through, false), words, spaced(before, false).len)
	left, right := words_in(src[start..end], words, occurrence)
	w.finish(db, t)!
	if left < 0 { return Selection{projected.live(start), projected.live(end), label, false} }
	return Selection{projected.live(start + left), projected.live(start + right), label, true}
}
