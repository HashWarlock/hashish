module roomplugins

import hashish.internal.model { parse_json }
import json2

const folder_listing_error = 'Invalid local plugin package or folder listing'

// Limits apply to a whole layer, including all scoped repositories. An
// expression is charged by its number of expanded alternatives. Matches
// count before exclusions and deduplication so neither evades the limit.
struct ListingBudget {
mut:
	patterns     int = 128
	alternatives int = 256
	checks       int = 16_384
	match_work   int = 16_777_216
	matches      int = 1024
}

// json2 retains only the last duplicate key. Comparing object member
// counts rejects even escaped aliases that could hide an exclusion.
fn package_members(value json2.Any) int {
	mut total := 0
	match value {
		map[string]json2.Any {
			total += value.len
			for _, child in value { total += package_members(child) }
		}
		[]json2.Any {
			for child in value { total += package_members(child) }
		}
		else {}
	}
	return total
}

fn package_unique(text string, value json2.Any) bool {
	mut count := 0
	mut quoted := false
	mut escaped := false
	for c in text {
		if escaped {
			escaped = false
		} else if c == `"` {
			quoted = !quoted
		} else if quoted {
			escaped = c == `\\`
		} else if c == `:` {
			count++
		}
	}
	return count == package_members(value)
}

// No package or no listing means the ordinary repository rules. A broken
// package, empty list or invalid member always stops discovery instead.
fn (mut r FolderReader) package_listing(dir string) ![]string {
	r.entries(dir)!
	text, problem := r.selection_text(dir + '/package.json')
	if problem == 'missing' { return []string{} }
	if problem != '' || !discovery_json(text, plugin_file_bytes, 64) {
		return error(folder_listing_error)
	}
	value := parse_json(text) or { return error(folder_listing_error) }
	if value !is map[string]json2.Any || !package_unique(text, value) {
		return error(folder_listing_error)
	}
	chord := value.as_map()['chord'] or { return []string{} }
	if chord !is map[string]json2.Any { return error(folder_listing_error) }
	entries := chord.as_map()['plugins'] or { return []string{} }
	if entries !is []json2.Any || entries.as_array().len !in 1 .. 65 {
		return error(folder_listing_error)
	}
	mut patterns := []string{}
	for item in entries.as_array() {
		if item !is string { return error(folder_listing_error) }
		patterns << item.str()
	}
	return patterns
}

fn listing_pattern(input string) !string {
	if input.len == 0 || input.len > plugin_glob_bytes || input.starts_with('/')
		|| input.contains_any('\\:') || input.bytes().any(it < 32 || it > 126) {
		return error(folder_listing_error)
	}
	if input in ['.', './'] { return '.' }
	path := input.trim_string_left('./').trim_string_right('/')
	if path == '' || path.split('/').any(it in ['', '.', '..']) {
		return error(folder_listing_error)
	}
	return path
}

fn (mut budget ListingBudget) compile(pattern string) !PluginGlob {
	glob := compile_glob(pattern) or { return error(folder_listing_error) }
	budget.alternatives -= glob.alternatives.len
	if budget.alternatives < 0 { return error(folder_limit_error) }
	return glob
}

fn (mut budget ListingBudget) check(glob PluginGlob, path string) !bool {
	budget.checks -= glob.alternatives.len
	if budget.checks < 0 { return error(folder_limit_error) }
	// Bound the matcher's worst-case atom × byte work even when a layer
	// has long directory names and many variable-width wildcard atoms.
	for alternative in glob.alternatives {
		budget.match_work -= alternative.atoms.len * path.len
		if budget.match_work < 0 { return error(folder_limit_error) }
	}
	return glob.matches(path)
}

fn (mut budget ListingBudget) include(path string, mut found map[string]bool) ! {
	budget.matches--
	if budget.matches < 0 { return error(folder_limit_error) }
	found[path] = true
}

// One shared walk for all positive wildcards. Chord stops at six levels
// and only enters a folder when a remaining segment could match below it.
fn (mut r FolderReader) walk_listing(dir string, prefix string, depth int, includes []PluginGlob,
	mut found map[string]bool) ! {
	for name in r.entries(dir)! {
		if name.starts_with('.') || name == 'node_modules' { continue }
		path := dir + '/' + name
		if r.info(path)!.get_filetype() != .directory { continue }
		if name.bytes().any(it < 32 || it > 126) { return error(folder_listing_error) }
		relative := prefix + name
		mut descend := false
		for glob in includes {
			if r.budget.check(glob, relative)! { r.budget.include(relative, mut found)! }
			if depth < 6 && glob.may_match_below(relative) { descend = true }
		}
		if descend { r.walk_listing(path, relative + '/', depth + 1, includes, mut found)! }
	}
}

// Match explicit paths against the actual case of every directory entry,
// including on case-insensitive filesystems. A root itself has no name,
// while "." inside a named repository refers to that repository.
fn (mut r FolderReader) listed_folder(repo string, dir string, relative string) ! {
	mut name := repo
	mut current := dir
	if relative != '.' {
		for part in relative.split('/') {
			bare := if name == '' { part.trim_string_left('@') } else { part }
			if !folder_segment(bare) || part !in r.entries(current)! {
				return error(folder_listing_error)
			}
			name = if name == '' { part } else { name + '/' + part }
			current += '/' + part
			if r.info(current)!.get_filetype() != .directory { return error(folder_listing_error) }
		}
	}
	if name == '' || current.split('/').len >= 64 { return error(folder_listing_error) }
	// A listed folder may have its own package. Validate it, but never
	// expand another listing in place of the repository's explicit choice.
	if current != dir { r.package_listing(current)! }
	r.dirs[name] = true
	if r.dirs.len + r.files.len > 128 { return error(folder_limit_error) }
}

fn (mut r FolderReader) listed_repository(repo string) !bool {
	dir := if repo == '' { r.path } else { r.path + '/' + repo }
	patterns := r.package_listing(dir)!
	if patterns.len == 0 { return false }
	r.budget.patterns -= patterns.len
	if r.budget.patterns < 0 { return error(folder_limit_error) }
	mut includes := []PluginGlob{}
	mut excludes := []PluginGlob{}
	mut found := map[string]bool{}
	for entry in patterns {
		if entry.starts_with('!') {
			excludes << r.budget.compile(listing_pattern(entry[1..])!)!
			continue
		}
		pattern := listing_pattern(entry)!
		if pattern.contains_any('*?') {
			includes << r.budget.compile(pattern)!
		} else {
			r.budget.include(pattern, mut found)!
		}
	}
	if includes.len > 0 { r.walk_listing(dir, '', 1, includes, mut found)! }
	mut members := 0
	for path in found.keys().sorted() {
		mut excluded := false
		for glob in excludes {
			if r.budget.check(glob, path)! {
				excluded = true
				break
			}
		}
		if excluded { continue }
		r.listed_folder(repo, dir, path)!
		members++
	}
	if members == 0 { return error(folder_listing_error) }
	return true
}

// A physical folder has a single owner. Refuse ambiguous case variants on
// every OS, including a directory that contains another selected directory.
fn (r FolderReader) check_names() ! {
	mut keys := map[string]bool{}
	for names in [r.dirs.keys(), r.files.keys()] {
		for name in names {
			key := name.to_lower_ascii()
			if key in keys { return error(folder_facet_error) }
			keys[key] = true
		}
	}
	for name, _ in keys {
		mut current := name
		for current.contains('/') {
			current = current.all_before_last('/')
			if current in keys { return error(folder_listing_error) }
		}
	}
}
