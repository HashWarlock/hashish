module roomregistry

// The page grammar in Pi route.ts (MIT, docs/vroom/PI-LICENSE).
// These are local addresses for a page host, never filesystem paths,
// network locations, authority tokens or browser history state.
import encoding.utf8
import hashish.internal.contracts
import net.urllib

const page_reserved = ['-', 'g', 'p', 'settings', 't']
const page_limit = 65536

pub struct PageTarget {
pub:
	kind      string
	workspace string
	id        string
}

pub struct PageRoute {
pub:
	kind   string = 'unknown'
	target PageTarget
	path   []string
	face   PageFace
	piece  []string
	from   string
	stray  bool
}

pub struct PageModal {
pub:
	kind  string = 'none'
	id    string
	piece []string
}

pub struct PageLink {
pub:
	page  string
	route PageRoute
	modal PageModal
}

// Dotted kebab case. Each part starts with an ASCII letter.
fn view_name(value string) bool {
	if value.len !in 1 .. 257 { return false }
	mut start := true
	mut dash := false
	for b in value {
		if b >= 97 && b <= 122 {
			start = false
			dash = false
			continue
		}
		if start { return false }
		if b.is_digit() {
			dash = false
			continue
		}
		if dash { return false }
		if b == 45 {
			dash = true
			continue
		}
		if b != 46 { return false }
		start = true
	}
	return !start && !dash
}

fn route_segment(value string) !string {
	text := urllib.path_unescape(value) or { return error(refused) }
	if !utf8.validate_str(text) { return error(refused) }
	return text
}

fn route_segments(value string) ![]string {
	mut out := []string{}
	for raw in value.split('/') {
		if raw == '' { continue }
		if out.len == 512 { return error(refused) }
		out << route_segment(raw)!
	}
	return out
}

fn route_choice(value string) string {
	decoded := urllib.query_unescape(value) or { return '' }
	return if view_name(decoded) { decoded } else { '' }
}

fn route_modal(value string) PageModal {
	bad := PageModal{ kind: 'malformed' }
	parts := route_segments(value) or { return bad }
	if parts.len == 0 || !view_name(parts[0]) { return bad }
	return PageModal{'modal-route', parts[0], parts[1..].clone()}
}

fn local_page(text string) bool {
	return text.len <= page_limit && text.starts_with('/') && !text.starts_with('//')
		&& !text.contains('\\') && !text.contains('#') && utf8.validate_str(text)
		&& !text.bytes().any(it < 32 || it == 127)
}

// Split the query before decoding. An escaped slash in a modal piece is
// data. A plus in a modal piece stays literal. Choice fields are form data.
pub fn page_link(text string) PageLink {
	if !local_page(text) { return PageLink{} }
	mut modal := PageModal{}
	mut query := map[string]string{}
	mut kept := []string{}
	path := text.all_before('?')
	if text.contains('?') {
		for field in text.all_after_first('?').split('&') {
			name := field.all_before('=')
			raw := if field.contains('=') { field.all_after_first('=') } else { '' }
			if name == 'modal' {
				if modal.kind == 'none' { modal = route_modal(raw) }
				continue
			}
			kept << field
			key := urllib.query_unescape(name) or { continue }
			if key in ['app', 'view', 'from'] && key !in query { query[key] = route_choice(raw) }
		}
	}
	page := if kept.len > 0 { path + '?' + kept.join('&') } else { path }
	route := read_page(path, query) or { PageRoute{} }
	return PageLink{page, route, modal}
}

fn read_page(path string, fields map[string]string) !PageRoute {
	parts := route_segments(path)!
	// A host must start with a resolved local address. Do not resolve
	// parent segments, even if a caller percent-encoded them.
	if parts.any(it in ['.', '..']) { return error(refused) }
	mut face := PageFace{}
	if fields['app'] != '' { face = PageFace{ kind: 'app', id: fields['app'] } }
	if parts.len == 0 || parts[0] == '-' {
		if 'app' in fields && 'view' in fields { return error(refused) }
		return PageRoute{ kind: 'home', face: face, piece: if parts.len == 0 {
			[]string{}
		} else {
			parts[1..].clone()
		} }
	}
	arrival := parts[0] == 'at'
	first := if arrival { 2 } else { 1 }
	if parts.len <= first || parts[first - 1] != 'w' || parts[first] in page_reserved {
		return error(refused)
	}
	mut at := first + 1
	for !arrival && at < parts.len && parts[at] !in page_reserved { at++ }
	workspace := parts[at - 1]
	rows := if arrival { []string{} } else { parts[first..at].clone() }
	mut target := PageTarget{ kind: 'workspace', workspace: workspace }
	if at < parts.len && parts[at] in ['t', 'p', 'g'] {
		if at + 1 >= parts.len || parts[at + 1] in page_reserved { return error(refused) }
		kind := match parts[at] {
			't' { 'thing' }
			'p' { 'person' }
			else { 'group' }
		}
		mut id := parts[at + 1]
		if kind == 'group' && id.starts_with('~') {
			id = route_segment(id[1..])!
			if id == '' { return error(refused) }
		}
		target = PageTarget{kind, workspace, id}
		at += 2
	}
	settings := at < parts.len && parts[at] == 'settings'
	if !contracts.page_route_settings(settings, target.kind == 'workspace', target.kind == 'thing') {
		return error(refused)
	}
	if settings { at++ }
	if at < parts.len && parts[at] != '-' { return error(refused) }
	inner := if at == parts.len { []string{} } else { parts[at + 1..].clone() }
	if !contracts.page_route_choices(arrival, 'app' in fields, 'view' in fields, 'from' in fields,
		settings, inner.len > 0) {
		return error(refused)
	}
	stray := settings && ('app' in fields || 'view' in fields)
	if settings {
		origin := if !arrival && !stray && inner.len == 0 { fields['from'] } else { '' }
		face = PageFace{ kind: 'settings', from: origin }
	} else if fields['view'] != '' {
		face = PageFace{ kind: 'view', id: fields['view'] }
	}
	return PageRoute{
		kind:   if arrival { 'at' } else { 'target' }
		target: target
		path:   rows
		face:   face
		piece:  inner
		from:   if arrival { fields['from'] } else { '' }
		stray:  stray
	}
}
