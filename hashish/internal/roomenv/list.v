module roomenv

import hashish.internal.contracts
import hashish.internal.nativefs
import os
import time

pub struct ListOptions {
pub:
	hidden      bool = true
	gitignore   bool = true
	exclude     []string
	max_entries int = 50000
	max_bytes   int = 4194304
	timeout_ms  int = 10000
}

pub struct ListItem {
pub:
	path string
	kind string
}

pub struct Listing {
pub mut:
	entries   []ListItem
	truncated bool
}

struct Rule {
	base    string
	pattern string
	negated bool
	folder  bool
	rooted  bool
}

fn (e Environment) ignore_file(base string, filename string, mut rules []Rule) ! {
	path := os.join_path(base, filename)
	if !os.exists(path) || os.is_link(path) { return }
	data := nativefs.snapshot_under(e.directory, path_parts(e.directory, path)!, 1048576, none) or { return error(invalid) }
	for line in data.data.bytestr().split_into_lines() {
		mut text := line.trim_right(' ')
		if text == '' || text.starts_with('#') { continue }
		negative := text.starts_with('!')
		if negative || text.starts_with('\\!') || text.starts_with('\\#') { text = text[1..] }
		folder := text.ends_with('/')
		if folder { text = text.trim_right('/') }
		if text == '' { continue }
		if rules.len >= 4096 || text.len > 1024 { return error(invalid) }
		rules << Rule{base, text.trim_left('/'), negative, folder, text.contains('/')}
	}
}

fn ignored(path string, name string, folder bool, rules []Rule) bool {
	for i := rules.len - 1; i >= 0; i-- {
		rule := rules[i]
		if rule.folder && !folder { continue }
		candidate := if rule.rooted { path[rule.base.len + 1..].replace('\\', '/') } else { name }
		if candidate.match_glob(rule.pattern) { return !rule.negated }
	}
	return false
}

struct Traversal {
	options ListOptions
	timer   time.StopWatch
	repo    bool
mut:
	bytes  int
	result Listing
}

fn (e Environment) walk(path string, prefix string, depth int, mut rules []Rule, mut tree Traversal) ! {
	if depth > 128 { return error(invalid) }
	before := rules.len
	defer { rules.trim(before) }
	if tree.repo { e.ignore_file(path, '.gitignore', mut rules)! }
	mut names := os.ls(path) or { return error('permission_denied') }
	names.sort()
	for name in names {
		full := os.join_path(path, name)
		entry := metadata(full) or { continue }
		folder := entry.kind == 'directory'
		if !contracts.env_include(name.starts_with('.'), tree.options.hidden, name in tree.options.exclude,
			name == '.git', ignored(full, name, folder, rules)) {
			continue
		}
		relative := prefix + name
		if !contracts.env_list(tree.options.max_entries - tree.result.entries.len,
			tree.options.max_bytes - tree.bytes, relative.len, tree.timer.elapsed().milliseconds() >= tree.options.timeout_ms) {
			tree.result.truncated = true
			return
		}
		tree.bytes += relative.len + 2
		tree.result.entries << ListItem{relative, entry.kind}
		if folder {
			e.walk(full, relative + '/', depth + 1, mut rules, mut tree)!
			if tree.result.truncated { return }
		}
	}
}

pub fn (e Environment) list_files(path string, options ListOptions) !Listing {
	req := e.selection.request('list', path)
	e.require_access(req)!
	if options.max_entries < 0 || options.max_entries > 100000 || options.max_bytes < 0
		|| options.max_bytes > 15900000 || options.timeout_ms < 0 {
		return error(invalid)
	}
	full := rooted(e.directory, path, true, false)!
	if !os.is_dir(full) { return error('not_directory') }
	mut rules := []Rule{}
	mut parents := []string{}
	mut repo := false
	if options.gitignore {
		mut dir := full
		for {
			if os.exists(os.join_path(dir, '.git')) {
				repo = true
				e.ignore_file(dir, '.git/info/exclude', mut rules)!
				break
			}
			if dir == e.directory { break }
			dir = os.dir(dir)
			parents << dir
		}
		if repo {
			for parent in parents.reverse() { e.ignore_file(parent, '.gitignore', mut rules)! }
		}
	}
	mut tree := Traversal{ options: options, timer: time.new_stopwatch(), repo: repo }
	e.walk(full, '', 0, mut rules, mut tree)!
	e.require_access(req)!
	return tree.result
}
