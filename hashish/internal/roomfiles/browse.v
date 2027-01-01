module roomfiles

import encoding.utf16
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.nativefs

pub struct Entry {
pub:
	name   string
	path   string
	folder bool
	size   u64
	link   bool
}

pub struct File {
pub:
	kind string
	size i64
	text string
}

fn hidden(name string) bool {
	if name.to_lower_ascii() in ['thumbs.db', 'desktop.ini'] { return true }
	if !name.starts_with('.') || name in ['.gitignore', '.gitattributes', '.gitmodules', '.mailmap',
		'.github', '.gitlab', '.gitlab-ci.yml', '.pi', '.editorconfig', '.prettierignore',
		'.eslintignore', '.stylelintignore', '.markdownlint.json', '.browserslistrc', '.babelrc',
		'.npmrc', '.nvmrc', '.node-version', '.python-version', '.ruby-version', '.tool-versions',
		'.dockerignore', '.devcontainer', '.husky', '.pre-commit-config.yaml', '.env'] {
		return false
	}
	return !['.env.', '.prettierrc', '.eslintrc', '.stylelintrc'].any(name.starts_with(it))
}

struct Ordered {
	entry Entry
	units []u16
}

// JavaScript compares names by UTF-16 code units. Scalar or byte order
// would move supplementary characters past the high BMP.
fn before(a &Ordered, b &Ordered) int {
	if a.entry.folder != b.entry.folder { return if a.entry.folder { -1 } else { 1 } }
	for i in 0 .. int_min(a.units.len, b.units.len) {
		if a.units[i] != b.units[i] { return int(a.units[i]) - int(b.units[i]) }
	}
	return a.units.len - b.units.len
}

fn (w Workspace) entries(req Request, folders bool, show_hidden bool) ![]Entry {
	root := w.scope.mounts[req.machine] or { return error(unavailable) }
	rows := nativefs.directory_under(root, parts(req.path)!, component, 16384) or { return error(unavailable) }
	return sorted_entries(req, folders, show_hidden, rows)
}

fn sorted_entries(req Request, folders bool, show_hidden bool, rows map[string]nativefs.LocalEntry) []Entry {
	prefix := if req.path == '/' { '/' } else { req.path + '/' }
	mut sorted := []Ordered{cap: rows.len}
	for name, item in rows {
		if (folders && !item.folder) || (!show_hidden && hidden(name)) || !clean(name)
			|| prefix.len + name.len > 4096 {
			continue
		}
		entry := Entry{name, prefix + name, item.folder, item.size, item.link}
		sorted << Ordered{entry, utf16.encode(name)}
	}
	sorted.sort_with_compare(before)
	return sorted.map(it.entry)
}

pub fn (w Workspace) list(machine string, path string, folders bool, show_hidden bool) ![]Entry {
	lease := w.acquire(machine, path, 'list')!
	rows := w.entries(lease.request, folders, show_hidden)!
	w.recheck(lease)!
	return rows
}

fn (w Workspace) prefix(req Request, maximum int) !nativefs.LocalSnapshot {
	root := w.scope.mounts[req.machine] or { return error(unavailable) }
	snap := nativefs.prefix_under(root, parts(req.path)!, maximum) or { return error(unavailable) }
	if snap.file.size < 0 || snap.data.len != (if snap.file.size < maximum {
		int(snap.file.size)
	} else {
		maximum
	}) {
		return error(unavailable)
	}
	return snap
}

pub fn (w Workspace) read(machine string, path string) !File {
	lease := w.acquire(machine, path, 'read')!
	snap := w.prefix(lease.request, 1048576)!
	body := snap.data.bytestr()
	size := snap.file.size
	visible := contracts.workspace_text(size, !body.contains_u8(0) && utf8.validate_str(body) && clean(body))
	w.recheck(lease)!
	if !visible { return File{'download', size, ''} }
	return File{'text', size, body.trim_string_left('\xef\xbb\xbf')}
}
