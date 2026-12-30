module roomregistry

import encoding.utf8

// encodeURIComponent, with ':' left readable in regular path pieces.
// A synced group may itself contain a slash. One router decode must
// still leave just one segment for its identifier.
fn write_segment(s string, group bool) !string {
	if s.len > page_limit || s in ['', '.', '..'] || !utf8.validate_str(s) {
		return error(refused)
	}
	mut b := []u8{cap: s.len}
	hex := '0123456789ABCDEF'
	for x in s {
		if x.is_alnum() || x in [33, 39, 40, 41, 42, 45, 46, 95, 126] || (x == 58 && !group) {
			b << x
		} else {
			b << u8(37)
			b << hex[x >> 4]
			b << hex[x & 15]
		}
	}
	return b.bytestr()
}

fn write_segments(segments []string) !string {
	if segments.len > 512 { return error(refused) }
	mut encoded := []string{cap: segments.len}
	mut size := segments.len
	for segment in segments {
		part := write_segment(segment, false)!
		size += part.len
		if size > page_limit { return error(refused) }
		encoded << part
	}
	return encoded.join('/')
}

fn (t PageTarget) inner() ![]string {
	if t.workspace in page_reserved || t.workspace == '' { return error(refused) }
	if t.kind == 'workspace' && t.id == '' { return []string{} }
	if t.id == '' || t.id in page_reserved { return error(refused) }
	match t.kind {
		'thing' { return ['t', t.id] }
		'person' { return ['p', t.id] }
		'group' {
			if t.id.starts_with('~') || t.id.contains('/') || t.id.contains('\\') || t.id.contains_u8(0) {
				return ['g', '~' + write_segment(t.id, true)!]
			}
			return ['g', t.id]
		}
		else { return error(refused) }
	}
}

// Binding identity uses encoded fields so a slash in a target cannot
// collide with a second field or with an ancestor.
pub fn (t PageTarget) key() !string {
	mut segments := ['w', t.workspace]
	inner := t.inner()!
	if inner.len == 2 {
		segments[0] = inner[0]
		segments << t.id
	}
	return write_segments(segments)
}

fn (r PageRoute) choice() !string {
	face := r.face
	if r.from != '' {
		if !view_name(r.from) || r.kind != 'at' || face.kind !in ['none', 'settings']
			|| r.piece.len != 0 || face.from != '' {
			return error(refused)
		}
		return '?from=' + r.from
	}
	if face.kind in ['app', 'view'] {
		if !view_name(face.id) || face.from != '' { return error(refused) }
		return '?' + face.kind + '=' + face.id
	}
	if face.kind !in ['none', 'settings'] || face.id != '' { return error(refused) }
	if face.from != '' {
		if face.kind != 'settings' || r.kind != 'target' || r.piece.len != 0 || !view_name(face.from) {
			return error(refused)
		}
		return '?from=' + face.from
	}
	return ''
}

pub fn (r PageRoute) address() !string {
	mut parts := []string{}
	match r.kind {
		'home' {
			if r.path.len > 0 || r.target != PageTarget{} || r.face.kind !in ['app', 'none'] {
				return error(refused)
			}
		}
		'target', 'at' {
			if r.kind == 'at' {
				if r.path.len > 0 { return error(refused) }
				parts << ['at', 'w', r.target.workspace]
			} else {
				if r.path.len == 0 || r.target.workspace != r.path.last()
					|| r.path.any(it in page_reserved) {
					return error(refused)
				}
				parts << 'w'
				parts << r.path
			}
			parts << r.target.inner()!
			if r.face.kind == 'settings' {
				if r.target.kind !in ['workspace', 'thing'] { return error(refused) }
				parts << 'settings'
			}
		}
		else { return error(refused) }
	}
	if r.piece.len > 0 {
		parts << '-'
		parts << r.piece
	}
	answer := '/' + write_segments(parts)! + r.choice()!
	if answer.len > page_limit { return error(refused) }
	return answer
}

// Replace any existing modal value, preserving other fields byte for byte.
pub fn (link PageLink) overlay(id string, piece []string) !string {
	if !local_page(link.page) || !view_name(id) { return error(refused) }
	mut parts := [id]
	parts << piece
	joiner := if link.page.contains('?') { '&' } else { '?' }
	answer := link.page + joiner + 'modal=' + write_segments(parts)!
	if answer.len > page_limit { return error(refused) }
	return answer
}
