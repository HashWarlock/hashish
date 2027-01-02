module roomplugins

import encoding.utf8
import hashish.internal.contracts

const invalid_guide = 'Invalid guide or section'

pub struct GuideHead {
pub:
	title string
	summary string
}

pub struct GuideHeading {
pub:
	key string
	level int
	title string
	at int // offset in UTF-16 code units in the original file
}

pub struct GuideRow {
pub:
	key string
	level int
	title string
	own int
	span int
}

pub struct Guide {
	text string
	titles []string
pub:
	rows []GuideRow
}

fn guide_cut(text string, limit int, word bool) string {
	points := text.runes()
	mut count := 0
	mut end := 0
	mut space := 0
	for i,p in points {
		if count < limit && p == ` ` { space = i }
		count += prompt_width(p)
		if count < limit { end = i+1 }
		if count > limit {
			last := if word && space > 0 { space } else { end }
			return points[..last].string().trim_right(' \t') + '…'
		}
	}
	return text
}

fn guide_block(line string) bool {
	r := line.trim_left(' \t')
	if line.starts_with('    ') || r.starts_with('#') || r.starts_with('>') || r.starts_with('|')
		|| r.starts_with('<') || r.starts_with('~~~') || r.starts_with('```') { return true }
	if r.len >= 2 && r[0] in [`+`,`*`,`-`] && r[1] in [` `,`\t`] { return true }
	mut n := 0
	for n < r.len && r[n].is_digit() { n++ }
	return n != 0 && n+1 < r.len && r[n] in [`.`,`)`] && r[n+1] in [` `,`\t`]
}

pub fn guide_head(text string, fallback string) !GuideHead {
	if text.len > 1048576 || !utf8.validate_str(text) { return error(invalid_guide) }
	lines := text.replace('\r\n','\n').replace('\r','\n').split('\n')
	mut i := 0
	for i < lines.len && prompt_trim(lines[i]) == '' { i++ }
	mut title := fallback
	if i < lines.len {
		start := lines[i].trim_left(' ')
		if lines[i].len-start.len < 4 && (start.starts_with('# ') || start.starts_with('#\t')) {
			mut name := prompt_trim(start[1..])
			before := name.trim_right('#')
			if before == '' || before.ends_with(' ') || before.ends_with('\t') { name = prompt_trim(before) }
			if name != '' { title = name;i++ }
		}
	}
	for i < lines.len && prompt_trim(lines[i]) == '' { i++ }
	mut paragraph := []string{}
	for i < lines.len {
		line := prompt_trim(lines[i])
		if line == '' || guide_block(lines[i]) { break }
		paragraph << line
		i++
	}
	return GuideHead{title,guide_cut(paragraph.join(' '),600,true)}
}

// The host supplies top-level Markdown tokens, excluding headings in
// code, lists and quotes. Reject stale/out-of-order offsets, including
// the middle of a CRLF or a surrogate pair. No document cache.
pub fn guide_index(text string, headings []GuideHeading, whole bool) !Guide {
	if text.len > 4194304 || !utf8.validate_str(text) || headings.len > 65536 { return error(invalid_guide) }
	mut rows := []GuideRow{}
	mut titles := []string{}
	mut offsets := []int{len:headings.len+1}
	mut at, mut index := 0,0
	mut line_start := true
	for r in text.runes() {
		if index < headings.len && at == headings[index].at {
			h := headings[index]
			if !line_start || r in [`\r`,`\n`] || h.key != 'h'+(index+1).str()
				|| h.level !in 1 .. 7 || h.title.len > 65536 || !utf8.validate_str(h.title) {
				return error(invalid_guide)
			}
			offsets[index] = at
			index++
		}
		line_start = r in [`\n`,`\r`]
		at += prompt_width(r)
	}
	if index != headings.len { return error(invalid_guide) }
	offsets[index] = at
	if offsets[0] > 0 {
		rows << GuideRow{'h0',0,'',offsets[0],offsets[0]}
		titles << ''
	}
	// The nearest following heading of equal or lesser depth ends a
	// section. Scan backwards to keep long outlines linear.
	mut ends := []int{len:headings.len,init:at}
	mut stack := []int{}
	for i := headings.len-1; i >= 0; i-- {
		for stack.len != 0 && headings[stack.last()].level > headings[i].level { stack.pop() }
		if stack.len != 0 { ends[i] = offsets[stack.last()] }
		stack << i
	}
	for i,h in headings {
		end := contracts.guide_end(whole,i == 0,offsets[i+1],ends[i],at)
		if end < h.at { return error(invalid_guide) }
		rows << GuideRow{h.key,h.level,guide_cut(h.title,200,false),offsets[i+1]-h.at,end-h.at}
		titles << h.title
	}
	return Guide{text,titles,rows}
}

pub fn (g Guide) section(name string) !string {
	_, text := g.section_named(name)!
	return text
}

fn (g Guide) section_named(name string) !(string,string) {
	if name.len > 65536 { return error(invalid_guide) }
	key := name.len > 1 && name[0] == `h` && name[1..].bytes().all(it.is_digit())
	mut wanted := name
	if key {
		tail := name[1..].trim_left('0')
		wanted = if tail == '' { 'h0' } else { 'h'+tail }
	}
	mut start, mut end, mut at := -1,-1,0
	mut selected := ''
	for i,row in g.rows {
		if (key && row.key == wanted) || (!key && row.level > 0 && g.titles[i] == wanted) {
			if start >= 0 { return error('Ambiguous guide heading') }
			start,end = at,at+row.span
			selected = row.key
		}
		at += row.own
	}
	if start < 0 { return error(invalid_guide) }
	mut units, mut first := 0,0
	points := g.text.runes()
	for i,p in points {
		if units == start { first = i }
		units += prompt_width(p)
		if units == end { return selected, points[first..i+1].string() }
	}
	return error(invalid_guide)
}

// Split once at the last LF within each window, or at a complete
// Unicode scalar for a line longer than 30,000 UTF-16 code units.
pub fn guide_parts(text string) ![]string {
	if text.len > 4194304 || !utf8.validate_str(text) { return error(invalid_guide) }
	if text == '' { return [''] }
	points := text.runes()
	mut result := []string{}
	mut start := 0
	for start < points.len {
		mut last, mut units, mut end := start,0,start
		for end < points.len {
			units += prompt_width(points[end])
			if units > 30000 { break }
			if points[end] == `\n` { last = end+1 }
			end++
		}
		if end < points.len && last > start { end = last }
		result << points[start..end].string()
		start = end
	}
	return result
}
