module roomreviews

import encoding.utf16
import encoding.utf8
import hashish.internal.contracts

// The renderer reduces each CRLF to LF. The offsets below are measured
// in UTF-16, as are DOM ranges, live edits and the stored quote anchors.
struct LineMap {
	markdown string
	pairs    []int
}

fn line_map(text string) LineMap {
	if !text.contains('\r\n') { return LineMap{markdown: text} }
	mut pairs := []int{}
	mut pos := 0
	mut offset := 0
	for pos < text.len {
		if text[pos] == `\r` && pos + 1 < text.len && text[pos + 1] == `\n` {
			pairs << offset
			pos++
		}
		width := utf8_char_len(text[pos])
		pos += width
		offset += 1 + int(width == 4)
	}
	return LineMap{text.replace('\r\n', '\n'), pairs}
}

fn (m LineMap) below(at int, original bool) int {
	mut lo := 0
	mut hi := m.pairs.len
	for lo < hi {
		mid := lo + (hi - lo) / 2
		key := m.pairs[mid] + if original { mid } else { 0 }
		if key < at { lo = mid + 1 } else { hi = mid }
	}
	return lo
}

fn (m LineMap) live(at int) int {
	return at + m.below(at, false)
}

fn (m LineMap) rendered(at int) int {
	return at - m.below(at, true)
}

// Undo whitespace collapsing on a position in the rendered text.
fn visible_offset(text []u16, index int) int {
	mut at := 0
	for _ in 0 .. index {
		if at == text.len { break }
		if space(text[at]) {
			for at + 1 < text.len && space(text[at + 1]) { at++ }
		}
		at++
	}
	return at
}

pub struct Highlight {
pub:
	start int
	end   int
}

// The host supplies the current block bounds in normalized Markdown
// and the joined visible text of those blocks. Verify the live anchor
// before returning offsets into that visible text. No loose text search
// or fallback to a different occurrence after an edit.
pub fn (w Editor) highlight(revision int, first int, last int, anchor Selection,
	visible string) !Highlight {
	if !anchor.exact || anchor.selected.len !in 1 .. 8001 || visible.len > 6291456
		|| !utf8.validate_str(anchor.selected) || !utf8.validate_str(visible)
		|| visible.contains_u8(0) || anchor.selected.contains_u8(0) { return error(refused) }
	mut db, ticket := w.begin('select')!
	defer { db.close() }
	p := page(db)!
	if p.rev != revision || anchor.start < 0 || anchor.end > p.units || anchor.start >= anchor.end {
		return error(conflict)
	}
	mapping := line_map(p.body)
	src := utf16.encode(mapping.markdown)
	result := mark_in(mapping, src, first, last, anchor, visible)!
	w.finish(db, ticket)!
	return result
}

fn mark_in(mapping LineMap, src []u16, first int, last int, anchor Selection, visible string) !Highlight {
	lo := mapping.rendered(anchor.start)
	hi := mapping.rendered(anchor.end)
	if first > lo || last < hi || !boundary(src, first) || !boundary(src, last)
		|| !boundary(src, lo) || !boundary(src, hi) || lo >= hi || last - first > 20000
		|| mapping.live(lo) != anchor.start || mapping.live(hi) != anchor.end {
		return error(conflict)
	}
	words := utf16.encode(anchor.selected)
	_, stop, occurrence := find_words(src[first..last], words, -1, lo - first)
	if occurrence < 0 || !contracts.document_mark(lo, hi, first + stop, words.len, src.len) {
		return error(conflict)
	}
	text := spaced(visible, false)
	found := rendered_match(text, words, text.len, occurrence)
	if found < 0 { return error(conflict) }
	original := utf16.encode(visible)
	result := Highlight{visible_offset(original, found), visible_offset(original, found + words.len)}
	return result
}

// A saved draft is visible only to its author. Its label and original
// words never appear in worker output, the durable message or the
// highlight response. Stale requests cannot retrieve newer notes.
pub fn (w Editor) saved_highlights(revision int, request string, visible string) ![]Highlight {
	if w.scope.kind != 'person' || visible.len > 6291456 || !utf8.validate_str(visible)
		|| visible.contains_u8(0) { return error(refused) }
	mut db, ticket := w.begin('select')!
	defer { db.close() }
	p := page(db)!
	if p.rev != revision || batch(db, w.scope.principal)!.request != request { return error(conflict) }
	mut result := []Highlight{}
	mapping := line_map(p.body)
	// A whole-view highlight uses the same single-block search limit
	// as a selection. Larger pages can use highlight per block.
	if request != '' && units(mapping.markdown) <= 20000 && visible.len <= 80000
		&& read_rows(db, 'PRAGMA user_version', [], 1)! != [['1']] {
		src := utf16.encode(mapping.markdown)
		rows := read_rows(db, "SELECT first_unit,last_unit,selected FROM notes WHERE owner=? AND selected<>'' ORDER BY position",
			[w.scope.principal], 50)!
		for row in rows {
			start, end := number(row[0])!, number(row[1])!
			if start >= end || end > p.units || row[2].len > 8000 || !safe(row[2]) { return error(refused) }
			label := Selection{start, end, row[2], true}
			item := mark_in(mapping, src, 0, src.len, label, visible) or { continue }
			result << item
		}
	}
	w.finish(db, ticket)!
	return result
}

// Match only the source blocks touched by each private note. This keeps
// comments usable even on documents longer than the single-search limit.
// Offsets are for the concatenated text nodes, excluding list bullets.
pub fn (w Editor) reader_marks(revision int, request string) ![]Highlight {
	if w.scope.kind != 'person' || request == '' { return error(refused) }
	mut db, ticket := w.begin('select')!
	defer { db.close() }
	p := page(db)!
	if p.rev != revision || batch(db, w.scope.principal)!.request != request { return error(conflict) }
	mut result := []Highlight{}
	if read_rows(db, 'PRAGMA user_version', [], 1)! != [['1']] {
		mapping := line_map(p.body)
		src := utf16.encode(mapping.markdown)
		blocks := render_document(p.body)
		mut visible := []string{cap: blocks.len}
		mut offsets := []int{cap: blocks.len}
		mut at := 0
		for block in blocks {
			text := block.visible()
			offsets << at
			visible << text
			at += units(text)
		}
		rows := read_rows(db, "SELECT first_unit,last_unit,selected FROM notes WHERE owner=? AND selected<>'' ORDER BY position",
			[w.scope.principal], 50)!
		for row in rows {
			start, end := number(row[0])!, number(row[1])!
			if start >= end || end > p.units || row[2].len > 8000 || !safe(row[2]) { return error(refused) }
			lo, hi := mapping.rendered(start), mapping.rendered(end)
			mut first := -1
			mut last := -1
			for i, block in blocks {
				if block.start <= lo && lo < block.end { first = i }
				if block.start < hi && hi <= block.end {
					last = i
					break
				}
			}
			if first < 0 || last < first || blocks[last].end - blocks[first].start > 20000 { continue }
			label := Selection{start, end, row[2], true}
			item := mark_in(mapping, src, blocks[first].start, blocks[last].end, label,
				visible[first..last + 1].join('')) or { continue }
			result << Highlight{offsets[first] + item.start, offsets[first] + item.end}
		}
	}
	w.finish(db, ticket)!
	return result
}
