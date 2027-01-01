module roommentions

import encoding.base64
import hashish.internal.contracts
import hashish.internal.model { str_field }
import hashish.internal.roomimages
import json2

const text_cut = "the text past this message's limit was left out; read it with your tools"
const image_cut = "images past this message's limit were left out"
const unavailable = "this session's agents may not read it; a person can give them a role where it is"
const timeout = 'it took too long to read'
const broken = 'it could not be read'
const close_tag = '</mention>'

struct Portion {
	text  string
	lines int
}

// Stop at the first character past either bound, including on long
// unbroken strings. Validate only the exported portion of type output.
fn cut_text(text string, lines int, bytes int) Portion {
	if lines <= 0 || bytes <= 0 { return Portion{} }
	mut stop := 0
	mut count := 1
	for stop < text.len && stop < bytes {
		width := utf8_char_len(text[stop])
		if width <= 0 || stop + width > bytes || stop + width > text.len { break }
		if text[stop] == `\n` {
			if count == lines { break }
			count++
		}
		stop += width
	}
	return if stop == 0 { Portion{} } else { Portion{text[..stop], count} }
}

fn block(text string) json2.Any {
	return {
		'type': json2.Any('text')
		'text': text
	}
}

fn attr(key string, value string) string {
	escaped := value.replace('&', '&amp;').replace('"', '&quot;').replace('<', '&lt;').replace('>', '&gt;')
	return ' ' + key + '="' + escaped + '"'
}

fn attributes_ok(values map[string]string) bool {
	if values.len > 16 { return false }
	for k, v in values {
		if k.len !in 1 .. 65 || !k[0].is_letter() || k.bytes().any(!it.is_alnum() && it != `_`)
			|| k in ['type', 'n', 'label', 'failed', 'available', 'reason', 'over', 'cut']
			|| !word(v, 4096) {
			return false
		}
	}
	return true
}

fn attrs(values map[string]string) string {
	mut text := ''
	for k, v in values { text += attr(k, v) }
	return text
}

fn cut_attr(text string) string {
	return if text == '' { '' } else { attr('cut', words(text)) }
}

struct Answer {
	index  int
	result Expansion
	reason string
	report bool
}

struct Budget {
mut:
	bytes  int = 204800
	images int
}

struct Placed {
	outcome string
	content []json2.Any
}

fn image_ok(obj map[string]json2.Any) bool {
	data := str_field(obj, 'data')
	mime := str_field(obj, 'mimeType')
	if obj.len != 3 || data.len !in 1 .. 1048577 || mime !in ['image/png', 'image/jpeg', 'image/gif',
		'image/webp'] {
		return false
	}
	raw := base64.decode(data)
	return base64.encode(raw) == data && roomimages.matches_header(raw, mime)
}

fn (mut left Budget) place(m Mark, n int, answer Answer, share int) !Placed {
	kind := m.request.kind.replace('.', '__').replace('-', '_')
	start := '<mention' + attr('n', n.str()) + attr('type', kind) + attrs(m.access.ids)
	label := attr('label', words(m.label))
	value := answer.result
	if n > 20 {
		return Placed{'over', [block(start + label + attr('over', "past this message's first 20 mentions: not read") + '/>')]}
	}
	if !m.access.known || answer.reason != '' {
		reason := if m.access.known { answer.reason } else { 'this Pi has no mention type ' + kind }
		return Placed{'failed', [block(start + label + attr('failed', words(reason)) + '/>')]}
	}
	if !m.access.readable || value.unavailable {
		return Placed{'unavailable', [block(start + label + attr('available', 'false') + attr('reason', unavailable) + '/>')]}
	}
	if !attributes_ok(value.attributes) || value.attributes.keys().any(it in m.access.ids)
		|| value.content.len > 4096 || value.cut.len > 4096 || !clean(value.cut) {
		return error(invalid)
	}
	head := start + attrs(value.attributes) + label
	reserve := head.len + 1 + int_max(cut_attr(value.cut).len, cut_attr(text_cut).len) + close_tag.len
	mut bytes := contracts.mention_space(left.bytes, reserve, share)
	mut lines := 2000
	mut images := 0
	mut cut := value.cut
	mut content := []json2.Any{}
	for item in value.content {
		if item !is map[string]json2.Any { return error(invalid) }
		obj := item.as_map()
		match str_field(obj, 'type') {
			'image' {
				if contracts.mention_image(left.images, images) {
					if !image_ok(obj) { return error(invalid) }
					content << item
					images++
				} else {
					cut = image_cut
				}
			}
			'text' {
				if obj.len != 2 || obj['text'] or { return error(invalid) } !is string {
					return error(invalid)
				}
				text := str_field(obj, 'text')
				fit := cut_text(text, lines, bytes)
				if fit.text != '' {
					if !clean(fit.text) { return error(invalid) }
					content << block(fit.text)
				}
				if fit.text.len != text.len { cut = text_cut }
				bytes -= fit.text.len
				lines -= fit.lines
			}
			else { return error(invalid) }
		}
	}
	left.images += images
	status := if cut == '' { 'expanded' } else { 'cut' }
	opening := head + cut_attr(cut)
	if content.len == 0 { return Placed{status, [block(opening + '/>')]} }
	content.prepend(block(opening + '>'))
	content << block(close_tag)
	return Placed{status, content}
}

struct Draft {
	entry      json2.Any
	expansions int
	cuts       int
}

fn (s Said) draft(g Grant, answers []Answer) !Draft {
	author := json2.Any({
		'kind':   json2.Any('person')
		'person': g.person
		'name':   g.name
	})
	sender := '<sender kind="person"' + attr('person', g.person) + attr('name', g.name) + '/>'
	mut content := [block(sender), block(s.text)]
	mut data := {
		'author': author
	}
	mut marks := []json2.Any{}
	mut left := Budget{}
	mut cuts := 0
	mut runs := 0
	share := contracts.mention_share(s.reads)
	for i, m in s.marks {
		answer := if i < answers.len { answers[i] } else { Answer{} }
		if i < s.reads && m.access.known { runs++ }
		placed := left.place(m, i + 1, answer, share)!
		if placed.outcome == 'cut' { cuts++ }
		for item in placed.content {
			text := str_field(item.as_map(), 'text')
			if text.len > left.bytes { return error(invalid) }
			left.bytes -= text.len
			content << item
		}
		marks << json2.Any({
			'type':    json2.Any(m.request.kind)
			'subject': m.request.subject
			'label':   m.label
			'at':      m.start
			'end':     m.end
			'outcome': placed.outcome
			'blocks':  placed.content.len
		})
	}
	if marks.len > 0 { data['mentions'] = marks }
	entry := json2.Any({
		'kind':  json2.Any('pi.harness.input')
		'data':  data
		'model': [json2.Any({
			'role':    json2.Any('user')
			'content': content
		})]
	})
	if !safe(entry) { return error(invalid) }
	return Draft{entry, runs, cuts}
}
