module roomgit

import hashish.internal.contracts

fn under(file string, folders map[string]int) bool {
	for i, ch in file {
		if ch == `/` && file[..i] in folders { return true }
	}
	return false
}

// Ask for one depth at a time. Querying both a parent and a child with
// ls-tree can hide an existing parent. Bound argv on Windows as well.
fn (repo Repo) existing(tree string, paths []string) !map[string]bool {
	mut existing := map[string]bool{}
	for start := 0; start < paths.len; {
		mut args := ['ls-tree', '-d', '--name-only', '-z', tree, '--']
		mut bytes := 0
		for start < paths.len && bytes + paths[start].len + 3 <= 12000 {
			bytes += paths[start].len + 3
			args << paths[start]
			start++
		}
		if bytes == 0 { return error(unavailable) }
		for dir in records(repo.must(args, 4194304)!)! {
			existing[dir] = true
		}
	}
	return existing
}

struct FolderCandidates {
	levels   [][]string
	counts   map[string]int
	examples map[string]string
}

// The path layer allows 64 components including the file. Keep depths
// relative to the requested folder, even if the first level is empty.
fn folder_candidates(rows []Change, folder string) !FolderCandidates {
	base := if folder == '' { 0 } else { folder.count('/') + 1 }
	mut added := map[string]int{}
	mut touched := map[string]bool{}
	mut example := map[string]string{}
	mut visits := 0
	for row in rows {
		mut depth := 0
		for i, ch in row.path {
			if ch != `/` { continue }
			depth++
			if depth <= base { continue }
			visits++
			if visits > 131072 { return error(unavailable) }
			dir := row.path[..i]
			if row.status == 'added' {
				added[dir]++
				example[dir] = row.path
			} else {
				touched[dir] = true
			}
		}
	}
	mut levels := [][]string{}
	for path, count in added {
		if !contracts.git_group(count, path in touched, false, false) { continue }
		level := contracts.git_folder_level(path.count('/') + 1, base)
		if level < 0 { return error(unavailable) }
		for levels.len <= level { levels << []string{} }
		levels[level] << path
	}
	return FolderCandidates{levels, added, example}
}

// Every child containing all of a parent's additions contains this
// example. Walk just that path instead of scanning unrelated candidates.
fn (c FolderCandidates) innermost(path string) string {
	file := c.examples[path]
	count := c.counts[path]
	mut inner := path
	for i, ch in file {
		if ch == `/` && i > path.len && c.counts[file[..i]] == count {
			inner = file[..i]
		}
	}
	return inner
}

fn group_entries(groups map[string]int) []Folder {
	mut result := []Folder{cap: groups.len}
	for path, count in groups { result << Folder{path, count} }
	result.sort_with_compare(sort_folder)
	return result
}

fn (repo Repo) groups(rows []Change, folder string, tree string) !map[string]int {
	candidates := folder_candidates(rows, folder)!
	mut result := map[string]int{}
	for paths in candidates.levels {
		asked := paths.filter(!under(it, result))
		if asked.len == 0 { continue }
		existing := repo.existing(tree, asked)!
		for path in asked {
			count := candidates.counts[path]
			if !contracts.git_group(count, false, path in existing, under(path, result)) {
				continue
			}
			result[candidates.innermost(path)] = count
		}
	}
	return result
}
