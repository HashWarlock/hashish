module main

@[wasm_import_namespace: 'mentions']
fn WASM.offer(row int)

fn compare(a int, b int) int {
	na := WASM.unit(a, -1)
	nb := WASM.unit(b, -1)
	for i := 0; i < na && i < nb; i++ {
		diff := WASM.unit(a, i) - WASM.unit(b, i)
		if diff != 0 { return diff }
	}
	return na - nb
}

// File-only searchFiles, or completeIn within an exact stage. All room
// files are visible regular files. Sort by descending rank and then by
// ascending path, retaining only the first 20 distinct results.
pub fn complete(count int) {
	if count < 1 || count > 64 { return }
	last := WASM.unit(0, -1)
	first := fragment(0, last)
	if first < 0 { return }
	mut rows := [20]int{}
	mut scores := [20]int{}
	mut used := 0
	for row := 1; row <= count; row++ {
		if !valid_path(row) || (first > 0 && !matches(row, 0, 0, first)) { continue }
		points := score(row, first, first, last)
		if points == 0 { continue }
		mut pos := 0
		for pos < used {
			lexical := if points == scores[pos] { compare(row, rows[pos]) } else { 0 }
			order := placement(points, scores[pos], lexical)
			if order == 0 { pos = 20 }
			if order <= 0 { break }
			pos++
		}
		if pos == 20 { continue }
		if used < 20 { used++ }
		for i := used - 1; i > pos; i-- {
			rows[i] = rows[i - 1]
			scores[i] = scores[i - 1]
		}
		rows[pos] = row
		scores[pos] = points
	}
	for i := 0; i < used; i++ { WASM.offer(rows[i]) }
}
