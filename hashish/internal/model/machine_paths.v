module model

// Purely lexical POSIX, drive and share paths, from Pi shared/full-paths.ts
// (MIT, docs/vroom/PI-LICENSE). No disk access or authority. Callers set
// their own byte or character budgets and validate the joined spelling.
pub fn machine_drive(name string) bool {
	return name.len == 2 && name[0].is_letter() && name[1] == `:`
}

pub fn machine_share(name string) bool {
	if !name.starts_with('\\\\') || name.contains('/') { return false }
	fields := name[2..].split('\\')
	return fields.len == 2 && fields[0] !in ['', '.', '..', '?'] && fields[1] !in ['', '.', '..']
}

pub fn machine_root(path string) int {
	if path.starts_with('/') { return 1 }
	if path.len >= 3 && machine_drive(path[..2]) && path[2] in [`/`, `\\`] { return 3 }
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

pub fn machine_names(text string, windows_path bool) []string {
	return if windows_path { text.replace('\\', '/').split('/') } else { text.split('/') }
}

pub fn machine_parts(base string, relative string, listing bool) !(string, []string) {
	full := !listing && machine_root(relative) > 0
	path := if full { relative } else { base }
	n := machine_root(path)
	if n == 0 { return error('Expected a full path') }
	root := if n == 1 { '/' } else { path[..n].trim_right('/\\').replace('/', '\\') + '\\' }
	mut names := []string{}
	for part in [path[n..], if full { '' } else { relative }] {
		for name in machine_names(part, n != 1) {
			if name in ['', '.'] { continue }
			if name == '..' {
				if names.len > 0 { names.pop() }
			} else {
				names << name
			}
		}
	}
	return root, names
}
