module roomreviews

// A bounded reader for release notes. All document material is text.
// Neither the Markdown nor an untrusted link supplies a DOM tag or HTML.
import hashish.internal.contracts
import hashish.internal.model
import strings

pub struct ReaderRun {
pub:
	kind string
	text string
	url  string
}

pub struct ReaderBlock {
pub:
	kind       string
	start      int
	end        int
	is_heading bool
	key        string
	runs       []ReaderRun
	rows       [][]string
	list       string
}

fn (b ReaderBlock) visible() string {
	mut out := strings.new_builder(64)
	for run in b.runs { out.write_string(run.text) }
	for row in b.rows {
		for cell in row { out.write_string(cell) }
	}
	return out.str()
}

fn link_ok(url string) bool {
	if url.len > 2048 || url.bytes().any(it <= 32 || it == 127 || it == `\\`) { return false }
	if url.starts_with('mailto:') {
		address := url[7..]
		return address.count('@') == 1 && !address.starts_with('@') && !address.ends_with('@')
			&& !address.contains_any('?#%')
	}
	if !url.starts_with('https://') && !url.starts_with('http://') { return false }
	host := url.all_after('://').all_before('/').all_before('?').all_before('#')
	return host != '' && !host.contains_any('@%') && !host.starts_with(':')
}

// Scan forward once. Track missing closers so a long unpaired prefix
// cannot cause a scan of the remaining line for every opening character.
fn reader_runs(text string) []ReaderRun {
	mut runs := []ReaderRun{}
	mut start := 0
	mut pos := 0
	mut no_link := false
	for pos < text.len {
		mut kind := ''
		mut width := 1
		mut url := ''
		mut last := -1
		mut next := -1
		if text[pos] == `[` && !no_link {
			label := text.index_after(']', pos + 1) or {
				no_link = true
				pos++
				continue
			}
			if label + 1 < text.len && text[label + 1] == `(` && label > pos + 1 {
				end := text.index_after(')', label + 2) or {
					no_link = true
					pos = label + 2
					continue
				}
				url = text[label + 2..end]
				kind = if link_ok(url) && (pos == 0 || text[pos - 1] != `!`) { 'link' } else { 'text' }
				if kind == 'text' { url = '' }
				last = label
				next = end + 1
			} else {
				pos = label + 1
				continue
			}
		} else if text[pos] == 96 || (pos + 1 < text.len && text[pos] in [`*`, `_`, `~`]
			&& text[pos] == text[pos + 1]) {
			width = if text[pos] == 96 { 1 } else { 2 }
			kind = if width == 1 { 'code' } else if text[pos] == `~` { 'del' } else { 'strong' }
			last = text.index_after(text[pos..pos + width], pos + width) or {
				pos += width
				continue
			}
			next = last + width
		}
		if last <= pos + width {
			pos += width
			continue
		}
		if start < pos { runs << ReaderRun{'text', text[start..pos], ''} }
		runs << ReaderRun{kind, text[pos + width..last], url}
		if runs.len > 4096 { return [ReaderRun{'text', text, ''}] }
		pos = next
		start = pos
	}
	if start < text.len { runs << ReaderRun{'text', text[start..], ''} }
	return runs
}

fn reader_prefix(line string) (string, int) {
	if line == '' { return '', 0 }
	if line.starts_with('> ') { return 'blockquote', 2 }
	if line.starts_with('```') || line.starts_with('~~~') { return 'pre', 3 }
	if line.len >= 2 && line[0] in [`*`, `+`, `-`] && line[1] == 32 {
		return 'ul', 2
	}
	mut n := 0
	for n < line.len && n < 6 && line[n] == `#` { n++ }
	if n > 0 && n < line.len && line[n] == 32 { return 'h' + n.str(), n + 1 }
	for n < line.len && n < 9 && line[n] in 48 .. 58 { n++ }
	if n > 0 && n + 1 < line.len && line[n] in [`.`, `)`] && line[n + 1] == 32
		&& line[0] in 48 .. 58 { return 'ol', n + 2 }
	return 'p', 0
}

fn table_row(line string) []string {
	trimmed := line.trim_space()
	if trimmed.len < 3 || !trimmed.starts_with('|') || !trimmed.ends_with('|')
		|| trimmed.count('|') > 129 { return []string{} }
	return trimmed[1..trimmed.len - 1].split('|').map(it.trim_space())
}

fn table_divider(line string, cells int) bool {
	if cells < 1 { return false }
	row := table_row(line)
	if row.len != cells { return false }
	for cell in row {
		dashes := cell.trim(':')
		if dashes.len < 3 || !dashes.bytes().all(it == `-`) { return false }
	}
	return true
}

fn literal_document(text string) []ReaderBlock {
	return [ReaderBlock{kind: 'pre', start: 0, end: units(text),
		key: model.sha('PRE\n' + text.trim_space()) + ':0', runs: [ReaderRun{'text', text, ''}]}]
}

// Offsets use the same normalized UTF-16 units as rendered_selection.
// Each list item has an independent place, even within the same list.
// Hashes are opaque handles for the DOM. The ordinal distinguishes repeats.
fn render_document(markdown string) []ReaderBlock {
	text := markdown.replace('\r\n', '\n')
	if text == '' { return []ReaderBlock{} }
	if !contracts.document_layout(text.len, text.count('\n') + 1, 0) { return literal_document(text) }
	lines := text.split('\n')
	mut starts := []int{len: lines.len}
	mut off := 0
	for i, line in lines {
		starts[i] = off
		off += units(line) + 1
	}
	mut blocks := []ReaderBlock{}
	mut seen := map[string]int{}
	mut nodes := 0
	mut i := 0
	for i < lines.len {
		begin := i
		line := lines[i]
		i++
		if line.trim_space() == '' { continue }
		tag, skip := reader_prefix(line)
		mut kind := tag
		mut list := ''
		mut runs := []ReaderRun{}
		mut rows := [][]string{}
		first := if line.trim_space().starts_with('|') { table_row(line) } else { []string{} }
		if tag == 'pre' {
			for i < lines.len && !lines[i].starts_with(line[..3]) { i++ }
			runs << ReaderRun{'text', lines[begin + 1..i].join('\n'), ''}
			if i < lines.len { i++ }
		} else if i < lines.len && table_divider(lines[i], first.len) {
			kind = 'table'
			rows << first
			i++
			for i < lines.len {
				row := table_row(lines[i])
				if row.len != first.len { break }
				rows << row
				i++
			}
			nodes += rows.len * (1 + first.len)
		} else {
			if tag in ['ul','ol'] {
				list = tag
				kind = 'li'
			}
			mut content := line[skip..]
			if kind == 'p' {
				for i < lines.len && lines[i].trim_space() != '' {
					next, _ := reader_prefix(lines[i])
					if next != 'p' || lines[i].trim_space().starts_with('|') { break }
					i++
				}
				if i > begin + 1 { content = lines[begin..i].join('\n') }
			}
			runs = reader_runs(content)
		}
		nodes += 1 + runs.len
		if !contracts.document_layout(text.len, lines.len, nodes) { return literal_document(text) }
		end := if i < lines.len { starts[i] - 1 } else { off - 1 }
		block := ReaderBlock{kind: kind, list: list, start: starts[begin], end: end,
			is_heading: kind.starts_with('h'), rows: rows, runs: runs}
		digest := model.sha(kind.to_upper() + '\n' + block.visible().trim_space())
		n := seen[digest]
		seen[digest] = n + 1
		blocks << ReaderBlock{...block, key: digest + ':' + n.str()}
	}
	return blocks
}
