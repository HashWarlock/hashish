module roomgitcomments

// See docs/vroom/PI-LICENSE. VCS selections use logical paths. Review
// tokens are checked on entry and never attached to a shared comment.
import encoding.utf16
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.nativefs

pub struct Selection {
pub:
	path     string
	side     string
	line     int
	end_line int
	quote    []string
	review   string
	from     string
	to       string
}

pub struct Span {
pub:
	from string
	to   string
}

pub struct Anchor {
pub:
	machine  string
	root     string
	path     string
	side     string
	line     int
	end_line int
	quote    []string
	range    Span
}

fn (s Session) text(value string, limit int) bool {
	return value.len <= limit * 4 && utf8.validate_str(value)
		&& (value.len <= limit || utf16.encode(value).len <= limit) && s.scope.repo.clean(value)
}

fn revision(id string) bool {
	return id == 'working' || (id.len in [40, 64] && id.bytes().all(it.is_hex_digit() && !it.is_capital()))
}

fn (s Session) valid(a Anchor) bool {
	return a.machine == s.scope.machine && a.root == s.folder && s.scope.repo.valid(a.path)
		&& a.side in ['old', 'new'] && a.line >= 1 && a.end_line >= a.line
		&& a.quote.len in 1 .. 51 && a.quote.all(s.text(it, 4000))
		&& revision(a.range.from) && revision(a.range.to)
}

fn clipped(line string) string {
	if line.len <= 4000 { return line }
	units := utf16.encode(line)
	if units.len <= 4000 { return line }
	// Never return half of a surrogate pair.
	last := if units[3999] >= 0xd800 && units[3999] <= 0xdbff { 3999 } else { 4000 }
	return utf16.decode(units[..last])
}

fn (s Session) lines(path string, first int, last int) ![]string {
	repo := s.scope.repo
	mut names := repo.folder.clone()
	names << path.split('/')
	repo.check()!
	file := nativefs.snapshot_under(repo.mount, names, 2097152, none) or { return error(refused) }
	repo.check()!
	text := file.data.bytestr()
	if !repo.clean(text) { return error(refused) }
	lines := text.split('\n')
	if first > lines.len { return error(refused) }
	end := int_min(last, int_min(lines.len, first + 49))
	return lines[first - 1..end].map(clipped(it))
}

fn (s Session) anchor(input Selection) !Anchor {
	if !s.scope.repo.valid(input.path) || input.side !in ['old', 'new']
		|| input.line < 1 || input.end_line < 1 || input.quote.len > 50 { return error(refused) }
	stack := s.scope.repo.stack() or { return error(refused) }
	ids := stack.revisions.map(it.revision)
	all := input.from == '' && input.to == '' && input.review == ''
	oldest := if all { ids.len - 1 } else { ids.index(input.from) }
	newest := if all { 0 } else { ids.index(input.to) }
	if !contracts.git_range(ids.len, oldest, newest, all || input.review == stack.review) {
		return error(refused)
	}
	last := int_max(input.line, input.end_line)
	quote := if input.quote.len == 0 {
		s.lines(input.path, input.line, last)!
	} else {
		input.quote.clone()
	}
	a := Anchor{s.scope.machine, stack.root, input.path, input.side, input.line, last,
		quote, Span{ids[oldest], ids[newest]}}
	if !s.valid(a) { return error(refused) }
	return a
}
