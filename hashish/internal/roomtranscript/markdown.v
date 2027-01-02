module roomtranscript

// Plain text for quoted previews (Pi quote-text.ts, MIT). Pre-index each
// potential closer, so malformed markup never requires a backtracking scan.
fn prefix(line []rune) int {
	mut start := 0
	mut i := skip_space(line, 0)
	if i <= 3 {
		mut k := i
		for k < line.len && line[k] == `#` { k++ }
		if k > i && k <= i + 6 && k < line.len && space(line[k]) {
			start = skip_space(line, k)
			i = start
		}
	}
	mut j := i
	if j < line.len && line[j] in [`-`, `*`, `+`] {
		j++
	} else {
		for j < line.len && line[j] >= `0` && line[j] <= `9` { j++ }
		if j > i && j < line.len && line[j] in [`.`, `)`] { j++ } else { j = i }
	}
	if j > i && j < line.len && space(line[j]) {
		start = skip_space(line, j)
		if start + 3 < line.len && line[start] == `[` && line[start + 1] in [` `, `x`, `X`]
			&& line[start + 2] == `]` && space(line[start + 3]) {
			start = skip_space(line, start + 3)
		}
	}
	i = skip_space(line, start)
	for i < line.len && line[i] == `>` {
		i++
		if i < line.len && space(line[i]) { i++ }
		start = i
	}
	return start
}

struct Span {
	width int
	end   int
}

// Each run closes at the next run of precisely that length. No sentinel
// characters are inserted into the text. An unmatched run has end zero.
fn spans(s []rune) []Span {
	mut found := []Span{len: s.len}
	mut next := map[int]int{}
	mut i := s.len
	for i > 0 {
		end := i
		i--
		if s[i] != 96 { continue }
		for i > 0 && s[i - 1] == 96 { i-- }
		width := end - i
		found[i] = Span{width, next[width]}
		next[width] = end
	}
	return found
}

fn labels(s []rune) []rune {
	if `[` !in s || `)` !in s { return s }
	code := spans(s)
	mut last := s.len - 1
	for s[last] != `)` { last-- }
	mut out := []rune{cap: s.len}
	mut failed := -1
	mut i := 0
	for i < s.len {
		if s[i] == 96 {
			end := if code[i].end > 0 { code[i].end } else { i + code[i].width }
			out << s[i..end]
			i = end
			continue
		}
		open := if s[i] == `!` { i + 1 } else { i }
		if open < last && open >= failed && s[open] == `[` {
			mut j := open + 1
			for j < s.len && s[j] != `]` {
				if s[j] == 96 {
					if code[j].end == 0 { break }
					j = code[j].end
				} else {
					j++
				}
			}
			if j + 2 <= last && s[j] == `]` && s[j + 1] == `(` {
				out << s[open + 1..j]
				i = j + 2
				for s[i] != `)` { i++ }
				i++
				continue
			}
			failed = j
		}
		out << s[i]
		i++
	}
	return out
}

fn line_end(c rune) bool {
	return c in [10, 13, 0x2028, 0x2029]
}

fn paired(s []rune) []rune {
	if s.len < 5 { return s }
	mut ends := []int{len: s.len}
	mut next := [3]int{}
	for k := s.len - 5; k >= 0; k-- {
		if line_end(s[k + 2]) {
			next = [3]int{}
			continue
		}
		// The span needs at least one character between the pairs.
		j := k + 3
		if s[j] == s[j + 1] {
			match s[j] {
				`*` { next[0] = j }
				`_` { next[1] = j }
				`~` { next[2] = j }
				else {}
			}
		}
		if s[k] == s[k + 1] {
			ends[k] = match s[k] {
				`*` { next[0] }
				`_` { next[1] }
				`~` { next[2] }
				else { 0 }
			}
		}
	}
	mut out := []rune{cap: s.len}
	mut i := 0
	for i < s.len {
		if ends[i] > i {
			out << s[i + 2..ends[i]]
			i = ends[i] + 2
		} else {
			out << s[i]
			i++
		}
	}
	return out
}

fn delimiter(c rune) bool {
	return !(c in [`*`, `_`] || (c >= `0` && c <= `9`) || (c >= `a` && c <= `z`)
		|| (c >= `A` && c <= `Z`))
}

fn unmarked(input []rune) []rune {
	if `*` !in input && `_` !in input && `~` !in input { return input }
	s := paired(input)
	mut closer := []int{len: s.len + 1}
	for k := s.len - 1; k >= 0; k-- {
		if s[k] in [`*`, `_`] && k > 0 && !space(s[k - 1])
			&& (k + 1 == s.len || delimiter(s[k + 1])) {
			closer[k] = k
		} else if !line_end(s[k]) {
			closer[k] = closer[k + 1]
		}
	}
	mut out := []rune{cap: s.len}
	mut i := 0
	for i < s.len {
		marker := if i == 0 && s[i] in [`*`, `_`] {
			0
		} else if delimiter(s[i]) {
			i + 1
		} else {
			-1
		}
		if marker >= 0 && marker + 1 < s.len && s[marker] in [`*`, `_`] && !space(s[marker + 1])
			&& closer[marker + 2] > 0 {
			if i < marker { out << s[i] }
			out << s[marker + 1..closer[marker + 2]]
			i = closer[marker + 2] + 1
		} else {
			out << s[i]
			i++
		}
	}
	return out
}

fn plain_spans(s []rune) []rune {
	if 96 !in s { return unmarked(s) }
	code := spans(s)
	mut out := []rune{cap: s.len}
	mut start := 0
	mut i := 0
	for i < s.len {
		if s[i] != 96 {
			i++
			continue
		}
		span := code[i]
		if span.end == 0 {
			i += span.width
			continue
		}
		out << unmarked(s[start..i])
		out << s[i + span.width..span.end - span.width]
		i = span.end
		start = i
	}
	out << unmarked(s[start..])
	return out
}

pub fn plain_text(markdown string) string {
	mut joined := []rune{cap: markdown.len}
	mut first := true
	for raw in markdown.split('\n') {
		line := raw.runes()
		_, marker := fence_marker(line)
		if marker > 0 { continue }
		if !first { joined << ` ` }
		first = false
		joined << line[prefix(line)..]
	}
	mut words := []rune{cap: joined.len}
	mut gap := false
	for c in plain_spans(labels(joined)) {
		if space(c) {
			gap = words.len > 0
		} else {
			if gap { words << ` ` }
			words << c
			gap = false
		}
	}
	return words.string()
}

// Public partial text supplied by the caller. Drop unmatched markers while
// streaming, preserving line breaks between nonempty display lines.
pub fn display_lines(markdown string) string {
	mut lines := []string{}
	for raw in markdown.split('\n') {
		line := plain_text(raw).replace_each(['**', '', '__', '', '~~', '', '`', ''])
		if line != '' { lines << line }
	}
	return lines.join('\n')
}
