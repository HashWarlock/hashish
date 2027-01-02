module roomfiles

import encoding.utf16
import hashish.internal.contracts

pub struct FileHit {
pub:
	path   string
	kind   string
	score  int
	placed string
}

pub struct FileMatches {
pub:
	entries []FileHit
	partial bool
}

fn not_cancelled() bool {
	return false
}

@[params]
pub struct LookupOptions {
pub:
	folders_only bool
	cancelled    fn () bool = not_cancelled
}

struct RankedFile {
	path   string
	folder bool
	score  int
	last   bool
	units  []u16
	placed string
}

fn dotted(value string) bool {
	return value.starts_with('.') || value.contains('/.') || value.contains('\\.')
}

fn earlier(a &RankedFile, b &RankedFile, completion bool) bool {
	if a.last != b.last { return !a.last }
	if a.score != b.score { return a.score > b.score }
	if completion && a.folder != b.folder { return a.folder }
	for i in 0 .. int_min(a.units.len, b.units.len) {
		if a.units[i] != b.units[i] { return a.units[i] < b.units[i] }
	}
	return a.units.len < b.units.len
}

// Keep only the best twenty. A later folder can still beat the last
// equally ranked file. Search breaks ties by the entire relative path.
struct FileRanking {
	query        PreparedLabel
	completion   bool
	folders_only bool
	prefer_plain bool
	limit        int = 20
mut:
	top []RankedFile
}

fn file_ranking(query string, completion bool, folders_only bool) !FileRanking {
	return FileRanking{
		query:        mention_query(query)!
		completion:   completion
		folders_only: folders_only
		prefer_plain: !dotted(query)
	}
}

fn (mut r FileRanking) offer(path string, folder bool) ! {
	if r.folders_only && !folder { return }
	score := if r.query.folded == '' { 1 } else { r.query.rank(prepare_label(path)!) }
	if score <= 0 { return }
	r.insert(RankedFile{path, folder, score, r.prefer_plain && dotted(path), utf16.encode(path), ''})
}

fn (mut r FileRanking) insert(item RankedFile) {
	mut lo := 0
	mut hi := r.top.len
	for lo < hi {
		middle := (lo + hi) / 2
		if earlier(&item, &r.top[middle], r.completion) { hi = middle } else { lo = middle + 1 }
	}
	if lo >= r.limit { return }
	if r.top.len == r.limit { r.top.trim(r.limit - 1) }
	r.top.insert(lo, item)
}

fn (r FileRanking) finish(partial bool) !FileMatches {
	mut ceiling := 100
	mut rows := []FileHit{cap: r.top.len}
	for item in r.top {
		ceiling = contracts.lookup_score(item.score, ceiling)
		if ceiling == 0 { return error(unavailable) }
		rows << FileHit{item.path, if item.folder { 'directory' } else { 'file' }, ceiling, item.placed}
	}
	return FileMatches{rows, partial}
}

// FileIndexRequest is sent only to a trusted index configured by the
// signed-in host. Return paths relative to folder, with no leading slash.
pub struct FileIndexRequest {
pub:
	scope       Request
	max_entries int
	timeout_ms  int
	exclude     []string
	completion  bool
}

// A host can supply pre-resolved links for one completion step. The
// target is a logical path on the same machine. Omit the file or directory
// kind when the target is missing. A path alone cannot resolve a link.
pub struct FileIndexLink {
pub:
	name   string
	placed string
	kind   string
}

pub struct FileIndexResult {
pub:
	entries     []Entry
	links       []FileIndexLink
	truncated   bool
	unsupported bool
}

pub fn (w Workspace) with_file_index(index fn (FileIndexRequest) !FileIndexResult) Workspace {
	return Workspace{ ...w, index: index }
}

// A search and completion use the same access rules as a listing.
// Existing mounts never follow a symlink, hard link or reparse point.
pub fn (w Workspace) search(machine string, folder string, query string, opts LookupOptions) !FileMatches {
	return w.file_lookup(machine, folder, query, false, opts)!
}

pub fn (w Workspace) complete(machine string, folder string, prefix string, opts LookupOptions) !FileMatches {
	return w.file_lookup(machine, folder, prefix, true, opts)!
}

fn lookup_join(folder string, relative string) string {
	if relative == '' { return folder }
	return if folder == '/' { '/' + relative } else { folder + '/' + relative }
}

// Check every admitted folder on the caller thread. Keep the original
// generation across both the optional index and the native walk.
fn (w Workspace) lookup_guard(root Lease, path string) ! {
	w.recheck(root)!
	if path == root.request.path { return }
	child := w.acquire(root.request.machine, path, 'list')!
	if root.grant.generation != child.grant.generation || root.grant.tools != child.grant.tools {
		return error(unavailable)
	}
}

// Include the best forty link names before resolving ties with files.
// Neither the link name nor its target may widen the current grant.
fn (w Workspace) offer_links(lease Lease, links []FileIndexLink, mut rank FileRanking,
	mut seen map[string]bool) ! {
	mut candidates := FileRanking{ query: rank.query, prefer_plain: rank.prefer_plain, limit: 40 }
	mut targets := map[string]FileIndexLink{}
	for link in links {
		if link.name in seen { return error(unavailable) }
		seen[link.name] = true
		if !component(link.name) || !clean(link.name)
			|| lookup_join(lease.request.path, link.name).len > 4096 {
			continue
		}
		targets[link.name] = link
		candidates.offer(link.name, false)!
	}
	for item in candidates.top {
		mut link := targets[item.path]
		// A server-local scan returns names only. Resolve only shortlisted
		// links on the caller thread, under the original person and lease.
		if place := w.place {
			link = place(item.path) or { continue }
		}
		resolved := contracts.lookup_resolved(link.placed != '', link.kind == 'file',
			link.kind == 'directory', rank.folders_only)
		if !resolved { continue }
		parts(link.placed) or { continue }
		target := w.acquire(lease.request.machine, link.placed, 'list') or { continue }
		if !contracts.workspace_release(resolved, admitted(target.request, target.grant),
			lease.grant.tools == target.grant.tools, lease.grant.generation, target.grant.generation) {
			return error(unavailable)
		}
		rank.insert(RankedFile{ ...item, folder: link.kind == 'directory', placed: link.placed })
	}
}

fn (w Workspace) file_lookup(machine string, folder string, query string, step bool, opts LookupOptions) !FileMatches {
	if opts.cancelled() || query.len > 1020 || query.contains_u8(0)
		|| (step && (query.contains('/') || query.contains('\\') || query.runes().len > 255))
		|| (!step && query.runes().len > 200) {
		return error(unavailable)
	}
	lease := w.acquire(machine, folder, 'list')!
	mut rank := file_ranking(query, step, opts.folders_only)!
	mut reader := w.lookup_reader(lease)!
	defer { reader.stop() }
	mut pending := ['']
	mut scanned := 0
	mut partial := false
	mut indexed := w.index != none
	mut pos := 0
	for pos < pending.len {
		relative := pending[pos]
		path := lookup_join(folder, relative)
		w.lookup_guard(lease, path)!
		remaining := contracts.lookup_remaining(step, scanned)
		state := contracts.lookup_state(true, opts.cancelled(), reader.timer.elapsed().milliseconds(), remaining)
		if state == 0 { return error(unavailable) }
		if state == 2 {
			partial = true
			break
		}
		batch := reader.read(path, indexed, step, remaining, opts.cancelled)!
		w.lookup_guard(lease, path)!
		if batch.unsupported && indexed {
			indexed = false
			continue
		}
		if batch.failed {
			if indexed || step || pos == 0 { return error(unavailable) }
			pos++
			continue
		}
		if batch.scanned < batch.rows.len + batch.links.len || batch.scanned > remaining {
			return error(unavailable)
		}
		scanned += batch.scanned
		mut seen := map[string]bool{}
		for i, item in batch.rows {
			if i % 64 == 0 && opts.cancelled() { return error(unavailable) }
			name := item.path
			if name == '' || name.starts_with('/') || name.len > 4096 { return error(unavailable) }
			full := lookup_join(path, name)
			if full.len > 4096 { continue }
			if indexed {
				// The index is an optimization. It cannot widen a folder
				// grant, expose a restricted name or change a generation.
				if name in seen { return error(unavailable) }
				seen[name] = true
				names := name.split('/')
				if (step && names.len != 1) || names.any(it == '' || it in ['.', '..']) {
					return error(unavailable)
				}
				if (!step && 'node_modules' in names) || !names.all(component(it)) || !names.all(clean(it)) {
					continue
				}
				parts(full) or { continue }
				if names.len > 1 { w.lookup_guard(lease, full.all_before_last('/'))! }
			} else if !clean(full) || (!step && name == 'node_modules') {
				continue
			}
			match_path := if relative == '' { name } else { relative + '/' + name }
			if !indexed && !step && item.folder && full.count('/') < 64 { pending << match_path }
			if full.count('/') > 64 { continue }
			rank.offer(match_path, item.folder)!
		}
		if batch.links.len > 0 {
			w.offer_links(lease, batch.links, mut rank, mut seen)!
		}
		if batch.truncated {
			partial = true
			break
		}
		pos++
	}
	result := rank.finish(partial)!
	for hit in result.entries {
		w.lookup_guard(lease, lookup_join(folder, hit.path))!
		if hit.placed != '' { w.lookup_guard(lease, hit.placed)! }
	}
	fresh := w.authorize(lease.request)
	if !contracts.lookup_release(admitted(lease.request, lease.grant), admitted(lease.request, fresh),
		fresh.tools == lease.grant.tools, lease.grant.generation, fresh.generation, opts.cancelled(),
		result.entries.len) {
		return error(unavailable)
	}
	return result
}
