module roommentions

import encoding.utf16
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2
import strings

struct Mark {
	request Request
	label   string
	start   int
	end     int
	access  Subject
}

struct Said {
	text  string
	marks []Mark
	reads int
}

fn units(text string) int {
	mut count := 0
	for ch in text {
		if ch & 0xc0 != 0x80 { count++ }
		if ch >= 0xf0 { count++ }
	}
	return count
}

fn words(label string) string {
	if label.len <= 200 { return label }
	u := utf16.encode(label)
	if u.len <= 200 { return label }
	stop := if u[199] in 0xd800 .. 0xdc00 { 199 } else { 200 }
	return utf16.decode(u[..stop]) + '…'
}

fn request(scope Scope, item map[string]json2.Any) !Request {
	kind := str_field(item, 'type')
	if !word(kind, 800) || units(kind) > 200 || 'subject' !in item { return error(invalid) }
	return Request{scope, kind, field(item, 'subject')}
}

// Compute offsets after rewriting. Durable and the composer count UTF-16
// units, while the content budget counts UTF-8 bytes.
fn (h Host) said(scope Scope, parts []json2.Any) !Said {
	if parts.len == 0 || parts.len > 10000 { return error(invalid) }
	mut message := strings.new_builder(256)
	mut marks := []Mark{}
	mut size := 0
	for part in parts {
		if part is string {
			if part.len > 4000000 || !clean(part) { return error(invalid) }
			size += units(part)
			message.write_string(part)
		} else if part is map[string]json2.Any {
			if marks.len >= 100 || part.len != 4 || str_field(part, 'kind') != 'mention' {
				return error(invalid)
			}
			label := str_field(part, 'label')
			if !word(label, 16384) || units(label) > 4096 { return error(invalid) }
			r := request(scope, part)!
			access := h.lookup(r)!
			start := size
			size += 1 + units(label)
			// Unknown types have no schema and cannot contribute a subject to
			// Durable or a template, even if they occur after the read limit.
			checked := if access.known { r } else { Request{scope, r.kind, json2.null} }
			marks << Mark{checked, label, start, size, access}
			message.write_string('@' + label)
		} else {
			return error(invalid)
		}
		if size > 1000000 { return error(invalid) }
	}
	text := message.str()
	reads := contracts.mention_reads(marks.len, size, text.trim_space() != '')
	if reads < 0 || !clean(text) { return error(invalid) }
	return Said{text, marks, reads}
}

fn (m Mark) as_part() json2.Any {
	return {
		'kind':    json2.Any('mention')
		'type':    m.request.kind
		'subject': m.request.subject
		'label':   m.label
	}
}

fn (s Said) parts() []json2.Any {
	mut parts := []json2.Any{}
	mut offset := 0
	mut at := 0
	for m in s.marks {
		start := offset
		for at < m.start {
			width := utf8_char_len(s.text[offset])
			offset += width
			at += if width == 4 { 2 } else { 1 }
		}
		if start < offset { parts << json2.Any(s.text[start..offset]) }
		parts << m.as_part()
		offset += 1 + m.label.len
		at = m.end
	}
	if offset < s.text.len { parts << json2.Any(s.text[offset..]) }
	return parts
}

// Templates may reorder or omit existing references. They cannot
// introduce an unrequested subject, change its label or multiply reads.
fn (s Said) permits(next Said) bool {
	mut counts := map[string]int{}
	for m in s.marks { counts[model.digest(m.as_part())]++ }
	for m in next.marks {
		key := model.digest(m.as_part())
		if counts[key] <= 0 { return false }
		counts[key]--
	}
	return true
}

fn (m Mark) still_allowed(h Host) bool {
	if !m.access.readable { return true }
	fresh := h.lookup(m.request) or { return false }
	return fresh.readable && fresh.generation == m.access.generation
		&& fresh.ids == m.access.ids && fresh.tools == m.access.tools
}

fn (s Said) recheck(h Host) ! {
	for m in s.marks[..s.reads] {
		if !m.still_allowed(h) { return error(denied) }
	}
}
