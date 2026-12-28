module roomenv

import crypto.sha256
import hashish.internal.contracts
import hashish.internal.nativefs
import os

pub struct Target {
pub:
	path      string
	recursive bool
	hidden    bool
	exclude   []string
}

pub struct Change {
pub:
	kind  string
	paths []string
	code  string
}

struct Snapshot {
mut:
	records map[string]string
	folders map[string]bool
	total   i64
}

@[noinit]
pub struct Watch {
	env     Environment
	targets []Target
	limit   int
mut:
	previous map[string]string
	stopped  bool
}

fn (e Environment) observe(path string, reported string, target Target, depth int, limit int, mut scan Snapshot) ! {
	if depth > 128 || scan.records.len >= 100000 { return error(invalid) }
	if !os.exists(path) && !os.is_link(path) { return }
	info := metadata(path)!
	stat := os.lstat(path) or { return }
	mut signature := '${info.kind}/${stat.dev}/${stat.inode}/${info.size}/${info.mtime_ms}'
	if info.kind == 'file' {
		scan.total += info.size
		if scan.total > 67108864 { return error(invalid) }
		parts := path_parts(e.directory, path)!
		content := nativefs.snapshot_under(e.directory, parts, maximum, none) or { return error(invalid) }
		signature += sha256.sum(content.data).hex()
	} else if info.kind == 'symlink' {
		// A link below a directory is a leaf. Only explicitly selected
		// symlinks are resolved before observation.
		signature += os.readlink(path) or { '' }
	}
	scan.records[reported] = signature
	if info.kind != 'directory' || (depth > 0 && !target.recursive) { return }
	scan.folders[path] = true
	if scan.folders.len > limit { return error(invalid) }
	names := os.ls(path) or { return error(invalid) }
	for name in names {
		if !contracts.env_include(name.starts_with('.'), !target.hidden, name in target.exclude, false, false) {
			continue
		}
		e.observe(os.join_path(path, name), os.join_path(reported, name), target, depth + 1, limit, mut scan)!
	}
}

fn (w &Watch) snapshot() !map[string]string {
	mut scan := Snapshot{}
	for target in w.targets {
		req := w.env.selection.request('watch', target.path)
		w.env.require_access(req)!
		reported := w.env.absolute(target.path)!
		path := rooted(w.env.directory, target.path, true, true)!
		w.env.observe(path, reported, target, 0, w.limit, mut scan)!
	}
	for target in w.targets {
		w.env.require_access(w.env.selection.request('watch', target.path))!
	}
	return scan.records
}

pub fn (e Environment) watch(targets []Target, max_directories int) !&Watch {
	if targets.len < 1 || targets.len > 128 || max_directories < 1 || max_directories > 65536 {
		return error(invalid)
	}
	mut snapshot_targets := []Target{}
	for target in targets {
		snapshot_targets << Target{ ...target, exclude: target.exclude.clone() }
	}
	mut w := &Watch{ env: e, targets: snapshot_targets, limit: max_directories }
	w.previous = w.snapshot()!
	return w
}

pub fn (mut w Watch) stop() {
	w.stopped = true
	w.previous.clear()
}

// One owner polls independently of writes. Report removals as well as new
// paths. An unreadable or over-budget tree stops the watch exactly once.
pub fn (mut w Watch) poll() Change {
	if w.stopped { return Change{} }
	mut code := ''
	next := w.snapshot() or {
		code = if err.msg() in [lost, 'aborted'] { err.msg() } else { invalid }
		map[string]string{}
	}
	mut paths := []string{}
	if code == '' {
		for path, stamp in next {
			if w.previous[path] != stamp { paths << path }
		}
		for path, _ in w.previous {
			if path !in next { paths << path }
		}
	}
	step := contracts.env_watch(w.stopped, code != lost, code == '', paths.len > 0)
	if step < 0 {
		w.stop()
		return Change{ kind: 'failed', code: code }
	}
	if step == 0 { return Change{} }
	w.previous = next.clone()
	paths.sort()
	return Change{ kind: 'paths', paths: paths }
}
