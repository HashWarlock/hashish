module roomgit

// Pi VCS word-diff.ts (MIT, docs/vroom/PI-LICENSE). Positions match the
// UTF-16 offsets used by the surface. No source bytes are modified.
import encoding.utf8
import hashish.internal.contracts

pub struct WordRange {
pub:
	start int
	end   int
}

pub struct WordPair {
pub:
	before []WordRange
	after  []WordRange
}

struct WordToken {
	text  string
	width int
	space bool
}

// ECMAScript \w and \s. Punctuation and non-ASCII letters are separate
// code points, including supplementary characters represented by two units.
fn word_kind(r rune) int {
	if (r >= `a` && r <= `z`) || (r >= `A` && r <= `Z`) || (r >= `0` && r <= `9`) || r == `_` {
		return 1
	}
	if (r >= 9 && r <= 13) || (r >= 0x2000 && r <= 0x200a)
		|| r in [rune(32), 0xa0, 0x1680, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff] {
		return 2
	}
	return 0
}

fn word_tokens(line string) ?([]WordToken, int) {
	if line.len > 4194304 || !utf8.validate_str(line) { return none }
	runes := line.runes()
	mut tokens := []WordToken{}
	mut cursor := 0
	mut length := 0
	for cursor < runes.len {
		if tokens.len == 400 { return none }
		from := cursor
		kind := word_kind(runes[from])
		cursor++
		for kind != 0 && cursor < runes.len && word_kind(runes[cursor]) == kind {
			cursor++
		}
		width := cursor - from + int(runes[from] > 0xffff)
		length += width
		tokens << WordToken{runes[from..cursor].string(), width, kind == 2}
	}
	return tokens, length
}

fn changed_ranges(tokens []WordToken, kept []bool) []WordRange {
	mut marks := []WordRange{}
	mut offset := 0
	mut gap := false
	for i, token in tokens {
		end := offset + token.width
		previous := marks.len > 0
		adjacent := previous && marks.last().end == offset
		if !kept[i] {
			if contracts.pane_join(true, previous, adjacent, gap) {
				marks[marks.len - 1] = WordRange{marks.last().start, end}
			} else {
				marks << WordRange{offset, end}
			}
			gap = false
		} else {
			gap = contracts.pane_join(token.space, previous, adjacent, gap)
		}
		offset = end
	}
	return marks
}

// Match whole tokens by longest common subsequence. On a tie advance
// on the removed side first. A changed line with little overlap stays plain.
pub fn pair_marks(before string, after string) ?WordPair {
	left, n := word_tokens(before)?
	right, m := word_tokens(after)?
	if !contracts.pane_compare(left.len, right.len) { return none }
	width := right.len + 1
	mut lengths := []u16{len: (left.len + 1) * width}
	for i := left.len - 1; i >= 0; i-- {
		for j := right.len - 1; j >= 0; j-- {
			cell := i * width + j
			if left[i].text == right[j].text {
				lengths[cell] = lengths[cell + width + 1] + 1
			} else {
				lengths[cell] = if lengths[cell + width] >= lengths[cell + 1] {
					lengths[cell + width]
				} else {
					lengths[cell + 1]
				}
			}
		}
	}
	mut keep_left := []bool{len: left.len}
	mut keep_right := []bool{len: right.len}
	mut x, mut y, mut overlap := 0, 0, 0
	for x < left.len && y < right.len {
		cell := x * width + y
		if left[x].text == right[y].text {
			keep_left[x] = true
			keep_right[y] = true
			overlap += left[x].width
			x++
			y++
		} else if lengths[cell + width] >= lengths[cell + 1] {
			x++
		} else {
			y++
		}
	}
	if !contracts.pane_mark(overlap, if n > m { n } else { m }) { return none }
	return WordPair{changed_ranges(left, keep_left), changed_ranges(right, keep_right)}
}

fn run_end(rows []ReviewLine, start int, change string) int {
	mut end := start
	for end < rows.len && rows[end].kind == 'line' && rows[end].change == change { end++ }
	return end
}

// Only adjacent runs in the same hunk can pair. The old and new row
// numbers stay separate from the index into the rendered patch.
pub fn (patch ReviewPatch) word_changes() map[int][]WordRange {
	mut result := map[int][]WordRange{}
	mut cursor := 0
	for cursor < patch.rows.len {
		add := run_end(patch.rows, cursor, 'remove')
		stop := run_end(patch.rows, add, 'add')
		for i in 0 .. int_min(add - cursor, stop - add) {
			if pair := pair_marks(patch.rows[cursor + i].text, patch.rows[add + i].text) {
				result[cursor + i] = pair.before
				result[add + i] = pair.after
			}
		}
		cursor = if stop == cursor { cursor + 1 } else { stop }
	}
	return result
}
