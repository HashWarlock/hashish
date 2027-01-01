module roomfiles

// These are wire names, including paths belonging to machines running a
// different OS. Only Workspace.parts and a current grant can open a file.
import encoding.utf8
import net.urllib

pub struct MachinePath {
pub:
	root  string
	names []string
}

fn drive(name string) bool {
	return name.len == 2 && name[0].is_letter() && name[1] == `:`
}

fn share(name string) bool {
	if !name.starts_with('\\\\') || name.contains('/') { return false }
	fields := name[2..].split('\\')
	return fields.len == 2 && fields[0] !in ['', '.', '..', '?'] && fields[1] !in ['', '.', '..']
}

fn path_root(path string) int {
	if path.starts_with('/') { return 1 }
	if path.len >= 3 && drive(path[..2]) && path[2] in [`/`, `\\`] { return 3 }
	if !path.starts_with('\\\\') { return 0 }
	mut start := 2
	for i in 2 .. path.len {
		if path[i] !in [`/`, `\\`] { continue }
		if i == start { return 0 }
		if start != 2 { return i + 1 }
		start = i + 1
	}
	return if start > 2 && start < path.len { path.len } else { 0 }
}

fn split_names(text string, windows_path bool) []string {
	return if windows_path { text.replace('\\', '/').split('/') } else { text.split('/') }
}

fn (p MachinePath) separator() string {
	return if p.root == '/' { '/' } else { '\\' }
}

pub fn (p MachinePath) path() string {
	return p.root + p.names.join(p.separator())
}

// Resolve typed paths using their own root. A listing entry is always
// interpreted by the containing folder's rules, even when it looks full.
fn parse_machine_path(base string, relative string, listing bool) !MachinePath {
	if base.len > 4096 || relative.len > 4096 || !utf8.validate_str(base)
		|| !utf8.validate_str(relative) || base.contains('\x00') || relative.contains('\x00') {
		return error(unavailable)
	}
	full := !listing && path_root(relative) > 0
	path := if full { relative } else { base }
	n := path_root(path)
	if n == 0 { return error(unavailable) }
	root := if n == 1 { '/' } else { path[..n].trim_right('/\\').replace('/', '\\') + '\\' }
	mut names := []string{}
	for part in [path[n..], if full { '' } else { relative }] {
		for name in split_names(part, n != 1) {
			if name in ['', '.'] { continue }
			if name == '..' {
				if names.len > 0 { names.pop() }
			} else {
				names << name
			}
		}
	}
	result := MachinePath{root, names}
	if result.path().len > 4096 { return error(unavailable) }
	return result
}

pub fn machine_path(path string) !MachinePath {
	return parse_machine_path(path, '', false)!
}

pub fn placed_path(path string) bool {
	p := machine_path(path) or { return false }
	root := p.root[..p.root.len - 1]
	return p.path() == path && (p.root == '/' || drive(root) || share(root))
}

pub fn appended_path(base string, name string) !string {
	return parse_machine_path(base, name, true)!.path()
}

pub fn resolved_path(base string, name string) !string {
	return parse_machine_path(base, name, false)!.path()
}

pub fn (p MachinePath) parent() string {
	if p.names.len == 0 { return p.root }
	return p.root + p.names[..p.names.len - 1].join(p.separator())
}

pub fn (p MachinePath) below(base MachinePath) ![]string {
	if base.root != p.root || base.names.len > p.names.len
		|| p.names[..base.names.len] != base.names {
		return error(unavailable)
	}
	return p.names[base.names.len..].clone()
}

pub fn (p MachinePath) from_home(home MachinePath) !string {
	if home.names.len == 0 { return error(unavailable) }
	names := p.below(home)!
	if names.len == 0 { return '~' }
	return '~' + p.separator() + names.join(p.separator())
}

pub fn last_name(path string) string {
	n := path_root(path)
	names := split_names(path[n..], n != 1)
	for i := names.len - 1; i >= 0; i-- {
		if names[i] != '' { return names[i] }
	}
	return ''
}

// V slice offset (bytes). A share root always counts as a single unit.
pub fn last_separator(text string, base string) int {
	n := path_root(text)
	windows_path := n > 1 || (n == 0 && path_root(base) > 1)
	for i := text.len - 1; i >= n; i-- {
		if text[i] == `/` || (windows_path && text[i] == `\\`) { return i }
	}
	return n - 1
}

fn file_url_path(url string) !string {
	if !url.starts_with('file://') { return error(unavailable) }
	raw := url[7..].all_before('?').all_before('#')
	index := raw.index('/') or { return '/' }
	path := urllib.path_unescape(raw[index..])!
	if !utf8.validate_str(path) || path.contains('\x00') { return error(unavailable) }
	if path.len >= 4 && drive(path[1..3]) && path[3] == `/` { return path[1..] }
	return path
}

pub fn tool_path(name string, base string) !string {
	if name.len > 12800 || name.starts_with('~') { return error(unavailable) }
	parsed := file_url_path(name) or { name }
	return resolved_path(base, parsed)!
}

// The router does its own URL encoding around this inner encoding.
// Only the two exact escapes produced here are valid on the way back.
fn escape_name(name string) string {
	return name.replace('%', '%25').replace('\\', '%5C')
}

fn route_name(segment string) !string {
	name := segment.replace('%5C', '\\').replace('%25', '%')
	if name in ['', '.', '..'] || name.contains_any('/\x00') || !utf8.validate_str(name)
		|| escape_name(name) != segment {
		return error(unavailable)
	}
	return name
}

pub fn (p MachinePath) segments() []string {
	mut result := []string{cap: p.names.len + 1}
	if p.root != '/' { result << escape_name(p.root[..p.root.len - 1]) }
	for name in p.names { result << escape_name(name) }
	return result
}

pub fn segments_path(segments []string) !string {
	mut root := '/'
	mut names := []string{}
	mut size := 0
	if segments.len > 4096 { return error(unavailable) }
	for i, segment in segments {
		if segment.len > 12288 - size { return error(unavailable) }
		size += segment.len
		name := route_name(segment)!
		if i == 0 && (drive(name) || share(name)) {
			root = name + '\\'
		} else {
			if root != '/' && name.contains('\\') { return error(unavailable) }
			names << name
		}
	}
	p := MachinePath{root, names}
	if p.path().len > 4096 { return error(unavailable) }
	return p.path()
}
