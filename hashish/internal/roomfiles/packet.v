module roomfiles

import encoding.utf16
import hashish.internal.contracts
import hashish.internal.model { str_field }
import json2

const text_cut = "the text past this message's limit was left out; read it with your tools"
const document_kind = 'pi__markdown_documents__document'

@[params]
pub struct Budget {
pub:
	bytes  int = 51200
	lines  int = 2000
	images int = 4
}

struct Placed {
	content []json2.Any
	bytes   int
	images  int
}

fn words(label string) string {
	if label.len <= 200 { return label }
	units := utf16.encode(label)
	if units.len <= 200 { return label }
	stop := if units[199] in 0xd800 .. 0xdc00 { 199 } else { 200 }
	return utf16.decode(units[..stop]) + '…'
}

fn attr(key string, value string) string {
	escaped := value.replace('&', '&amp;').replace('"', '&quot;').replace('<', '&lt;').replace('>', '&gt;')
	return ' ' + key + '="' + escaped + '"'
}

fn text_block(text string) json2.Any {
	return {
		'type': json2.Any('text')
		'text': text
	}
}

fn cut_attr(value string) string {
	return if value == '' { '' } else { attr('cut', words(value)) }
}

// Count the markup itself against the shared byte budget. Only host
// metadata forms attributes. Keep text and images in distinct blocks.
fn place(n int, lease Lease, label string, value Expanded, bytes int, lines int, remaining int) !Placed {
	req := lease.request
	mut tag := '<mention' + attr('n', n.str())
	if req.machine == '' {
		tag += attr('type', document_kind) + attr('kind', document_kind) + attr('thing', req.path)
	} else {
		tag += attr('type', 'pi__files__file') + attr('machine', req.machine) + attr('path', req.path)
		if req.machine != lease.grant.tools { tag += attr('note', elsewhere) }
	}
	tag += attr('label', words(label))
	if value.image_note != '' { tag += attr('imageNote', value.image_note) }
	end := '</mention>'
	mut extra := cut_attr(value.cut)
	more := cut_attr(text_cut)
	room := remaining - tag.len - 1 - int_max(extra.len, more.len) - end.len
	limit := int_min(bytes, int_max(0, room))
	mut shown := value.text
	if shown != '' {
		// Unlike file decoding, fitting an already decoded string does
		// not strip another BOM or split a scalar.
		mut stop := 0
		mut count := 1
		for stop < shown.len {
			width := utf8_char_len(shown[stop])
			if width <= 0 || stop + width > limit { break }
			if shown[stop] == `\n` {
				if count >= lines { break }
				count++
			}
			stop += width
		}
		if stop < shown.len {
			shown = shown[..stop]
			extra = more
		}
	}
	tag += extra
	if shown == '' && value.mime == '' {
		tag += '/>'
		if tag.len > remaining { return error(unavailable) }
		return Placed{[text_block(tag)], tag.len, if value.omitted { 1 } else { 0 }}
	}
	tag += '>'
	total := tag.len + shown.len + end.len
	if total > remaining { return error(unavailable) }
	mut content := [text_block(tag)]
	if value.mime != '' {
		content << json2.Any({
			'type':     json2.Any('image')
			'data':     value.image
			'mimeType': value.mime
		})
	} else {
		content << text_block(shown)
	}
	content << text_block(end)
	return Placed{content, total, if value.mime == '' { 0 } else { 1 }}
}

struct Prepared {
	message json2.Any
	leases  []Lease
}

fn (w Workspace) packet(action string, prompt string, refs []json2.Any, budget Budget) !Prepared {
	if !contracts.workspace_limits(refs.len, budget.bytes, budget.lines, budget.images)
		|| prompt.len > 4096 || !clean(prompt) {
		return error(unavailable)
	}
	mut leases := []Lease{cap: refs.len}
	mut labels := []string{cap: refs.len}
	for item in refs {
		if item !is map[string]json2.Any { return error(unavailable) }
		ref := item.as_map()
		machine := str_field(ref, 'machine')
		path := str_field(ref, 'path')
		label := str_field(ref, 'label')
		if ref.len != (if machine == '' { 2 } else { 3 }) || label.len !in 1 .. 4097
			|| label.bytes().any(it < 32) || !clean(label) {
			return error(unavailable)
		}
		lease := w.acquire(machine, path, action)!
		leases << lease
		labels << label
	}
	mut remaining := 204800
	mut images := budget.images
	bytes := int_min(budget.bytes, remaining / refs.len)
	mut content := []json2.Any{}
	if prompt != '' { content << text_block(prompt) }
	for i, lease in leases {
		expanded := w.expand(lease, bytes, budget.lines, images)!
		block := place(i + 1, lease, labels[i], expanded, bytes, budget.lines, remaining)!
		remaining -= block.bytes
		images -= block.images
		for part in block.content { content << part }
	}
	packet := json2.Any({
		'role':    json2.Any('user')
		'content': content
	})
	// A later read may outlive an earlier grant. Release only a whole,
	// revalidated message, with no partial response on denial.
	for lease in leases { w.recheck(lease)! }
	return Prepared{packet, leases}
}

pub fn (w Workspace) preview(refs []json2.Any, budget Budget) !json2.Any {
	return w.packet('preview', '', refs, budget)!.message
}

// Re-resolve the references at send time. Never accept a preview or a
// caller-supplied block as model input.
pub fn (w Workspace) send(prompt string, refs []json2.Any, budget Budget) !json2.Any {
	if prompt.trim_space() == '' { return error(unavailable) }
	packet := w.packet('send', prompt, refs, budget)!
	response := w.generate(w.scope.provider, w.scope.model_id, packet.message) or { return error(unavailable) }
	// The adapter may have waited for a network reply. A withdrawn grant
	// cannot recall input already sent, but it must suppress the reply.
	for lease in packet.leases { w.recheck(lease)! }
	return response
}
