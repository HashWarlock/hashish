module roomfiles

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import hashish.internal.nativefs
import hashish.internal.roomfs
import hashish.internal.roomimages

const elsewhere = "it lives on another machine than where this conversation's tools run; to use your tools on it, move your location there with pi__sessions__session__configure"
const image_cut = "images past this message's limit were left out"

struct Expanded {
	text  string
	image string
	image_note string
	omitted bool
	mime  string
	cut   string
}

fn image_type(data []u8) string {
	head := data[..int_min(12, data.len)].bytestr()
	if head.starts_with('\x89PNG\r\n\x1a\n') { return 'image/png' }
	if head.starts_with('\xff\xd8\xff') { return 'image/jpeg' }
	if head.starts_with('GIF87a') || head.starts_with('GIF89a') { return 'image/gif' }
	if head.len == 12 && head.starts_with('RIFF') && head[8..] == 'WEBP' { return 'image/webp' }
	// BMP needs a plausible DIB signature. Text starting with BM stays text.
	if head.starts_with('BM') && data.len >= 18 && data[15] == 0 && data[16] == 0
		&& data[17] == 0 && (data[14] == 12 || (data[14] >= 40 && data[14] <= 124)) {
		return 'image/bmp'
	}
	return ''
}

fn folder(rows []Entry, path string) Expanded {
	if rows.len == 0 { return Expanded{ text: '(empty folder)' } }
	count := contracts.workspace_shown(rows.len)
	names := rows[..count].map(if it.folder { it.name + '/' } else { it.name })
	left := rows.len - count
	cut := if left == 0 { '' } else { '${left} more entries; list them with your tools (${path})' }
	return Expanded{ text: names.join('\n'), cut: cut }
}

fn document(markdown string, bytes int, lines int) Expanded {
	head := 'Text now:'
	source := markdown.split('\n')
	mut kept := 0
	mut left := bytes - head.len
	for line in source {
		if !contracts.workspace_line(left, lines - 1 - kept, line.len) { break }
		left -= line.len + 1
		kept++
	}
	cut := if kept == source.len {
		''
	} else {
		'${source.len - kept} more lines; pi__markdown_documents__document__read gives the whole document'
	}
	return Expanded{ text: head + '\n' + source[..kept].join('\n'), cut: cut }
}

fn (w Workspace) expand(lease Lease, bytes int, lines int, images int) !Expanded {
	req := lease.request
	if req.machine == '' {
		// A Markdown mention follows the current verified body. Pinned
		// lifecycle attachments still use the original revision and digest.
		body := durable.file(w.scope.root, req.product, req.room, req.path, 0) or { return error(unavailable) }
		return document(model.str_field(body.as_map(), 'content'), bytes, lines)
	}
	snap := w.prefix(req, int_max(18, bytes)) or {
		return folder(w.entries(req, false, true)!, req.path)
	}
	size := snap.file.size
	mime := image_type(snap.data)
	allowed := contracts.workspace_dispatch(req.action == 'send', lease.grant.model, true, w.scope.vision, images)
	if mime != '' {
		if contracts.workspace_format(size, true, allowed, false) != 2 {
			if images == 0 && w.scope.vision && size <= 20971520 {
				return Expanded{ cut: image_cut }
			}
			return Expanded{ cut: 'a binary file of ${size} bytes; not shown' }
		}
		// Only the same regular file, length and observed head can be
		// promoted from a bounded read to a whole image.
		w.recheck(lease)!
		root := w.scope.mounts[req.machine] or { return error(unavailable) }
		full := nativefs.snapshot_under(root, parts(req.path)!, 20971520, snap.file) or { return error(unavailable) }
		if full.data.len != size || full.data[..snap.data.len] != snap.data {
			return error(unavailable)
		}
		w.recheck(lease)!
		result := roomimages.prepare(full.data, mime, w.scope.image_limits)
		if result.data == '' { return Expanded{ cut: result.notes.join(' '), omitted: true } }
		return Expanded{ image: result.data, mime: result.mime, image_note: result.notes.join(' ') }
	}
	data := snap.data[..int_min(bytes, snap.data.len)].bytestr()
	text := roomfs.attachment_prefix(data, data.len < size, lines) or {
		return Expanded{ cut: 'a binary file of ${size} bytes; not shown' }
	}
	if contracts.workspace_format(size, false, false, clean(text.content)) != 1 {
		return error(unavailable)
	}
	cut := if text.truncated {
		'the file goes on after line ${text.lines}; read the rest with your read tool (${req.path})'
	} else {
		''
	}
	return Expanded{ text: text.content, cut: cut }
}
