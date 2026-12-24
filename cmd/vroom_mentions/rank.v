module main

// The browser passes one bounded query and up to 64 room paths. No file
// contents cross this boundary. Column -1 holds a row's length in UTF-16.
@[wasm_import_namespace: 'mentions']
fn WASM.unit(row int, col int) int

fn lower(c int) int {
	if c >= `A` && c <= `Z` { return c + 32 }
	return c
}

fn word(c int) bool {
	return (c >= `a` && c <= `z`) || (c >= `0` && c <= `9`)
}

// Compare a slice of query row zero with a label, without allocating any
// substrings. A label is a whole path or the basename in a selected stage.
fn matches(row int, at int, first int, last int) bool {
	if at + last - first > WASM.unit(row, -1) { return false }
	for i := first; i < last; i++ {
		if lower(WASM.unit(0, i)) != lower(WASM.unit(row, at + i - first)) { return false }
	}
	return true
}

fn starts_words(row int, offset int, first int, last int) bool {
	mut any := false
	mut i := first
	for i < last {
		if !word(lower(WASM.unit(0, i))) {
			i++
			continue
		}
		start := i
		for i < last && word(lower(WASM.unit(0, i))) { i++ }
		mut found := false
		for j := offset; j < WASM.unit(row, -1); j++ {
			if (j == offset || !word(lower(WASM.unit(row, j - 1)))) && matches(row, j, start, i) {
				found = true
				break
			}
		}
		if !found { return false }
		any = true
	}
	return any
}

// Roam rankLabel on the ASCII vocabulary of lifecycle paths. A nonempty
// punctuation-only query must actually occur in the label, in order.
fn score(row int, offset int, first int, last int) int {
	if first == last { return 1 }
	n := WASM.unit(row, -1)
	length := last - first
	if matches(row, offset, first, last) {
		if length == n - offset { return 100 }
		return 80
	}
	if starts_words(row, offset, first, last) { return 60 }
	for i := offset + 1; i <= n - length; i++ {
		if matches(row, i, first, last) { return 50 }
	}
	mut begin := -1
	mut pos := offset
	for i := first; i < last; i++ {
		for pos < n && lower(WASM.unit(row, pos)) != lower(WASM.unit(0, i)) { pos++ }
		if pos == n { return 0 }
		if begin == -1 { begin = pos }
		pos++
	}
	span := pos - begin
	points := (20 * length + span / 2) / span
	if points < 1 { return 1 }
	return points
}

// Public for comparisons against the upstream scorer. Completion removes
// the exact stage before ranking and never accepts whitespace in a path.
pub fn rank() int {
	mut slash := false
	for row := 0; row < 2; row++ {
		n := WASM.unit(row, -1)
		if n < 0 || n > 64 { return 0 }
		for j := 0; j < n; j++ {
			c := WASM.unit(row, j)
			if c > 127 { return 0 }
			if c == `/` { slash = row == 0 }
		}
	}
	if slash { return 0 }
	mut first := 0
	mut last := WASM.unit(0, -1)
	for first < last && space(WASM.unit(0, first)) { first++ }
	for last > first && space(WASM.unit(0, last - 1)) { last-- }
	return score(1, 0, first, last)
}
