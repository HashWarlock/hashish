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

fn (repo Repo) groups(rows []Change, folder string, tree string) !map[string]int {
	mut added := map[string]int{}
	mut touched := map[string]bool{}
	mut example := map[string]string{}
	mut visits := 0
	for row in rows {
		for i, ch in row.path {
			if ch != `/` || i <= folder.len { continue }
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
	mut levels := [][]string{len: 64}
	for path, count in added {
		if contracts.git_group(count, path in touched, false, false) {
			levels[path.count('/')] << path
		}
	}
	mut result := map[string]int{}
	for paths in levels {
		asked := paths.filter(!under(it, result))
		if asked.len == 0 { continue }
		existing := repo.existing(tree, asked)!
		for path in asked {
			count := added[path]
			if !contracts.git_group(count, path in touched, path in existing, under(path, result)) {
				continue
			}
			// Collapse a single-child chain to the deepest folder with the
			// same number of files. All such folders contain this example.
			file := example[path]
			mut inner := path
			for i, ch in file {
				if ch == `/` && i > path.len && added[file[..i]] == count {
					inner = file[..i]
				}
			}
			result[inner] = count
		}
	}
	return result
}
