module roomgit

import encoding.utf8
import hashish.internal.contracts

const bad_review = 'Invalid review patch'

pub struct ReviewNote {
pub:
	kind string
	source string
	target string
	mode string
}

pub struct ReviewLine {
pub:
	kind string
	change string
	old int = -1
	new int = -1
	old_index int = -1
	new_index int = -1
	old_start int
	new_start int
	no_newline bool
	text string
}

pub struct ReviewPatch {
pub:
	notes []ReviewNote
	rows []ReviewLine
	before []string
	after []string
}

fn hunk_number(value string, sign u8) !int {
	if value.len < 2 || value[0] != sign { return error(bad_review) }
	nums := value[1..].split(',')
	if nums.len !in [1,2] || !nums.all(it.len in 1 .. 10 && it.bytes().all(it.is_digit())) {
		return error(bad_review)
	}
	return nums[0].int()
}

fn review_note(line string) ?ReviewNote {
	if line.starts_with('Binary files ') || line == 'GIT binary patch' { return ReviewNote{kind:'binary'} }
	if line.starts_with('rename from ') { return ReviewNote{kind:'renamed',source:line[12..]} }
	if line.starts_with('copy from ') { return ReviewNote{kind:'copied',source:line[10..]} }
	if line.starts_with('new file mode ') { return ReviewNote{kind:'new',mode:line[14..]} }
	if line.starts_with('deleted file mode ') { return ReviewNote{kind:'deleted',mode:line[18..]} }
	if line.starts_with('old mode ') { return ReviewNote{kind:'mode',source:line[9..]} }
	if line.starts_with('new mode ') { return ReviewNote{kind:'mode',target:line[9..]} }
	return none
}

// A Patch comes from an already authorized one-file Git read. Never
// attach a comment to a truncated patch or to a subsequent file.
pub fn (p Patch) review() !ReviewPatch {
	if !contracts.review_patch(!p.cut,p.text.len,p.text.count('\n')+1) || !utf8.validate_str(p.text)
		|| p.text.contains('\x00') { return error(bad_review) }
	mut rows := []ReviewLine{}
	mut notes := []ReviewNote{}
	mut before := []string{}
	mut after := []string{}
	mut old, mut next := 0,0
	mut header := false
	lines := p.text.split('\n')
	for i,line in lines {
		if i+1 == lines.len && line == '' { break }
		if line.starts_with('diff --git ') {
			if header || rows.len != 0 { break }
			header = true
		}
		if line.starts_with('@@') {
			tokens := line.split_nth(' ',4)
			if tokens.len != 4 || tokens[0] != '@@' || !tokens[3].starts_with('@@') { return error(bad_review) }
			old = hunk_number(tokens[1],`-`)!
			next = hunk_number(tokens[2],`+`)!
			section := if tokens[3].starts_with('@@ ') { tokens[3][3..] } else { tokens[3][2..] }
			rows << ReviewLine{kind:'hunk',old_start:old,new_start:next,text:section}
			continue
		}
		if rows.len == 0 {
			if note := review_note(line) {
				if note.kind == 'mode' && notes.len > 0 && notes.last().kind == 'mode' {
					notes[notes.len-1] = ReviewNote{...notes.last(),target:note.target}
				} else { notes << note }
			}
			continue
		}
		if line.starts_with('\\') {
			if rows.last().kind == 'line' { rows[rows.len-1] = ReviewLine{...rows.last(),no_newline:true} }
			continue
		}
		sign := if line == '' { u8(32) } else { line[0] }
		if sign !in [`+`,`-`,` `] { return error(bad_review) }
		code := if line == '' { '' } else { line[1..] }
		remove := sign == `-`
		add := sign == `+`
		rows << ReviewLine{
			kind:'line'
			change: if add { 'add' } else if remove { 'remove' } else { 'same' }
			old: if add { -1 } else { old }
			new: if remove { -1 } else { next }
			old_index: if add { -1 } else { before.len }
			new_index: if remove { -1 } else { after.len }
			text:code
		}
		if !add { before << code;old++ }
		if !remove { after << code;next++ }
	}
	return ReviewPatch{notes,rows,before,after}
}

pub struct ReviewComment {
pub:
	id string
	parent string
	side string
	end_line int
	quote []string
}

pub struct ReviewThread {
pub:
	id string
	replies []string
	row int // -1 for an outdated thread
}

fn (p ReviewPatch) locate(start ReviewComment) int {
	mut on_side := []int{}
	q := start.quote
	for i,r in p.rows {
		if r.kind != 'line' { continue }
		n := if start.side == 'old' { r.old } else { r.new }
		if contracts.review_position(n >= 0,n == start.end_line,q.len != 0,q.len != 0 && r.text == q.last()) { return i }
		if n >= 0 { on_side << i }
	}
	if q.len == 0 || on_side.len < q.len { return -1 }
	// Linear-time search through just this side, even with repeated lines.
	mut prefix := []int{len:q.len}
	mut k := 0
	for i in 1 .. q.len {
		for k > 0 && q[i] != q[k] { k = prefix[k-1] }
		if q[i] == q[k] { k++ }
		prefix[i] = k
	}
	k = 0
	for index in on_side {
		text := p.rows[index].text
		for k > 0 && text != q[k] { k = prefix[k-1] }
		if text == q[k] { k++ }
		if k == q.len { return index }
	}
	return -1
}

pub fn (p ReviewPatch) threads(comments []ReviewComment) ![]ReviewThread {
	if comments.len > 2048 || p.rows.len > 65536 { return error(bad_review) }
	mut ids := map[string]bool{}
	mut roots := []ReviewComment{}
	mut replies := map[string][]string{}
	for c in comments {
		if c.id.len !in 1 .. 257 || c.parent.len > 256 || c.id in ids || c.quote.len > 4096 { return error(bad_review) }
		ids[c.id] = true
		if c.parent == '' {
			if c.side !in ['old','new'] || c.end_line < 1 { return error(bad_review) }
			roots << c
		} else { replies[c.parent] << c.id }
	}
	if roots.len*p.rows.len > 8000000 { return error(bad_review) }
	mut result := []ReviewThread{cap:roots.len}
	for start in roots { result << ReviewThread{start.id,replies[start.id],p.locate(start)} }
	return result
}
