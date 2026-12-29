module roomplugins

import hashish.internal.contracts
import hashish.internal.storage
import os

// Only a host may extend the checkout's read scope. The language scanner
// supplies names, never files or an ambient module resolution path.
pub struct NativeImports {
pub:
	roots []string
}

fn import_name(name string) bool {
	if name.len !in 1 .. 1025 { return false }
	parts := name.split('/')
	return parts.len <= 54 && parts.all(folder_segment(it) && !it[0].is_digit()
		&& it.bytes().all(it.is_alnum() || it == `_`))
}

fn intersects(a string, b string) bool {
	return a == b || a.starts_with(b + '/') || b.starts_with(a + '/')
}

fn (imports NativeImports) validate(path string, layout FacetLayout, dirs map[string]string) ! {
	if imports.roots.len > 64 { return error(folder_limit_error) }
	mut prefixes := []string{}
	for root in imports.roots {
		key := root.to_lower_ascii()
		// A built-in checkout can expose one plugin's contracts to
		// another. Never put the owner's entire directory on the path.
		relative := root.trim_string_left(path + '/')
		owner := relative.all_before('/')
		named := root == path + '/' + owner + '/contracts'
		reserved := contracts.fixture_import_reserved(intersects(key, 'sdk'),
			intersects(key, path.to_lower_ascii()), layout == .builtins, owner in dirs, named)
		if !contracts.fixture_import_root(import_name(root), reserved,
			prefixes.any(intersects(it, key)), prefixes.len) {
			return error(folder_input_error)
		}
		prefixes << key
	}
}

// Empty means an ordinary import outside the host's namespaces. A bare
// namespace is invalid since it would bring every sibling into the build.
fn (imports NativeImports) namespace(name string) string {
	lower := name.to_lower_ascii()
	for root in imports.roots {
		key := root.to_lower_ascii()
		if lower == key || lower.starts_with(key + '/') { return root }
	}
	return ''
}

struct ImportQueue {
mut:
	paths []string
	seen  map[string]bool
}

fn (mut q ImportQueue) include(mut files ModuleFiles, name string, manual bool) ! {
	scope := if manual { '' } else { files.imports.namespace(name) }
	scoped := manual || scope != ''
	if !scoped { return }
	key := name.to_lower_ascii()
	exact := (manual || name.starts_with(scope + '/'))
		&& (key !in files.spellings || files.spellings[key] == name)
	match contracts.fixture_import_edge(scoped, exact, manual || import_name(name),
		key in q.seen, q.paths.len) {
		0 { return }
		1 {
			files.spellings[key] = name
			q.seen[key] = true
			q.paths << name
		}
		else { return error(folder_input_error) }
	}
}

fn (mut q ImportQueue) follow(mut files ModuleFiles, paths []string) ! {
	for file in paths {
		for name in files.references[file] {
			q.include(mut files, name, false)!
		}
	}
}

// A missing automatic import is a build failure for its consumer. Unsafe
// paths, non-directories, and missing explicit host inputs fail discovery.
fn module_present(root string, name string) !bool {
	path := storage.local(root, name) or { return error(folder_input_error) }
	stat := os.lstat(path) or {
		if os.is_not_exist(err) { return false }
		return error(folder_input_error)
	}
	if stat.get_filetype() != .directory { return error(folder_input_error) }
	return true
}

// Keep one queue per consumer and one snapshot per distinct module. Mark
// the name when queued so diamonds and cycles cannot multiply the work.
fn (mut files ModuleFiles) dependencies(mut reader FolderReader, sources []string,
	declared []string, mut extra map[string]InputTree) ![]string {
	mut q := ImportQueue{}
	for name in declared { q.include(mut files, name, true)! }
	q.follow(mut files, sources)!
	for i := 0; i < q.paths.len; i++ {
		name := q.paths[i]
		if name !in extra {
			if !module_present(reader.root, name)! {
				if name in declared { return error(folder_input_error) }
				continue
			}
			extra[name] = files.tree(mut reader, name, false)!
		}
		q.follow(mut files, extra[name].paths)!
	}
	return q.paths.sorted()
}
