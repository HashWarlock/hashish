module roomgitpane

import encoding.utf16
import hashish.internal.contracts
import hashish.internal.roomgit

struct Form {
	id     int
	path   string
	method string
	target string
	span   roomgit.Range
	side   string
	first  int
	last   int
	quote  []string
mut:
	body     string
	detached bool
	saving   int
	failed   string
}

fn (p Pane) same(f Form) bool {
	return p.span.from == f.span.from && p.span.to == f.span.to
}

fn (p Pane) form_mode(f Form) int {
	return contracts.git_form_mode(p.same(f), p.busy(f.path), !f.detached,
		!p.sections[f.path].cut || f.method != 'comment', f.saving != 0)
}

fn (s Section) selection(side string, first int, last int) []string {
	if side !in ['new', 'old'] || first < 1 || last < first || last - first >= 50 { return [] }
	mut quote := []string{}
	for row in s.patch.rows {
		if row.kind != 'line' { continue }
		number := if side == 'old' { row.old } else { row.new }
		if number < first || number > last { continue }
		if number != first + quote.len || row.text.len > 16000
			|| (row.text.len > 4000 && utf16.encode(row.text).len > 4000) {
			return []
		}
		quote << row.text
	}
	if quote.len != last - first + 1 { return [] }
	return quote
}

fn (mut p Pane) reconcile(path string) {
	for i := p.forms.len - 1; i >= 0; i-- {
		f := p.forms[i]
		if f.path != path { continue }
		if !p.same(f) {
			p.forms.delete(i)
			continue
		}
		if f.method == 'comment' {
			p.forms[i].detached = p.sections[path].selection(f.side, f.first, f.last) != f.quote
		}
	}
}

fn (mut p Pane) edit(e Event) {
	if !p.active(e.path) || p.busy(e.path) || p.forms.len >= 128 { return }
	p.serial++
	mut form := Form{ id: p.serial, path: e.path, span: p.span, method: e.op, target: e.key }
	if e.op == 'line' {
		side := e.key.all_before(':')
		line := e.key.all_after(':').int()
		mut first, mut last := line, line
		mut replace := -1
		for i, f in p.forms {
			if f.method != 'comment' || f.path != e.path { continue }
			if f.saving > 0 || f.detached { return }
			replace = i
			form.body = f.body
			if e.shift && f.side == side {
				first, last = int_min(f.first, line), int_max(f.first, line)
			}
			break
		}
		quote := p.sections[e.path].selection(side, first, last)
		if quote.len == 0 { return }
		if replace >= 0 { p.forms.delete(replace) }
		form = Form{ ...form, method: 'comment', target: '', side: side, first: first, last: last, quote: quote }
	} else {
		mut found := false
		for note in p.notes {
			if note.id != e.key || note.path != e.path || (e.op == 'edit' && !note.mine) {
				continue
			}
			if e.op == 'edit' { form.body = note.body }
			found = true
			break
		}
		if !found { return }
		for f in p.forms {
			if f.method == e.op && f.path == e.path && f.target == e.key {
				p.focus = f.id.str()
				return
			}
		}
	}
	p.focus = form.id.str()
	p.forms.prepend(form)
}

fn (mut p Pane) change(e Event) {
	for i, f in p.forms {
		if f.id.str() != e.key || !p.same(f) || !p.active(f.path) { continue }
		if e.op == 'cancel' {
			p.forms.delete(i)
			return
		}
		if e.op == 'type' {
			if f.saving == 0 && e.value.len <= 32000 && utf16.encode(e.value).len <= 8000 {
				p.forms[i].body = e.value
			}
			return
		}
		if p.form_mode(f) != 2 || f.body.trim_space() == '' { return }
		id := p.send(Call{
			method:   f.method
			path:     f.path
			form:     f.id
			comment:  f.target
			body:     f.body
			side:     f.side
			line:     f.first
			end_line: f.last
			quote:    f.quote
		})
		p.forms[i].saving = id
		return
	}
}

fn (mut p Pane) saved(c Call, failure string) {
	for i, f in p.forms {
		if !contracts.git_accept_event(f.id, c.form, f.saving, c.id) { continue }
		if failure == '' {
			p.forms.delete(i)
		} else {
			p.forms[i].failed = failure
			p.forms[i].saving = 0
		}
		return
	}
}
