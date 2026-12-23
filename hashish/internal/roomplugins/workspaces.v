module roomplugins

import crypto.sha256

// Only compiled rules are shared. A result depends on the member's path
// relative to each potential install top, and is charged on every lookup.
struct WorkspaceRuleSet {
	include []PluginGlob
	exclude []PluginGlob
}

struct WorkspaceInclude {
	text string
	glob PluginGlob
}

fn workspace_path(path string) bool {
	if path == '.' { return true }
	if path.len !in 1 .. 4097 || !glob_ascii(path) { return false }
	parts := path.split('/')
	if parts.len > 64 { return false }
	// A scoped package can be below a workspace subfolder.
	for part in parts {
		if !folder_segment(part.trim_string_left('@')) { return false }
	}
	return true
}

// Chord first passes the pattern through posix() (one leading "./"),
// then removes an optional dot followed by leading slashes and strips
// trailing slashes. Embedded dots and separators remain literal.
fn workspace_pattern(raw string) !(string, bool) {
	mut bangs := 0
	for bangs < raw.len && raw[bangs] == `!` { bangs++ }
	mut pattern := raw[bangs..].trim_string_left('./')
	if pattern.starts_with('./') { pattern = pattern[1..] }
	pattern = pattern.trim('/')
	if '..' in pattern.split('/') { return error(folder_listing_error) }
	return pattern, bangs % 2 == 1
}

fn (mut budget ListingBudget) workspace_matches(patterns []PluginGlob, path string) !bool {
	for glob in patterns {
		if budget.check(glob, path)! { return true }
	}
	return false
}

// Re-inclusion compares pattern text, not the path of the candidate.
// Later positives first remove earlier negations that match their text.
// Any remaining negations then filter both positive patterns and paths.
fn (mut budget ListingBudget) workspace_rules(globs []string) !WorkspaceRuleSet {
	if globs.len > 64 { return error(folder_limit_error) }
	if globs.len == 0 { return WorkspaceRuleSet{} }
	for raw in globs {
		if raw.len > plugin_glob_bytes || !glob_ascii(raw) || raw.contains_any('\\:') {
			return error(folder_listing_error)
		}
	}
	// The printable ASCII guard makes this key unambiguous. Preserve order
	// and duplicates because both participate in negation handling.
	key := globs.join('\x00')
	if cached := budget.workspaces[key] { return cached }
	if globs.len > budget.patterns { return error(folder_limit_error) }
	budget.patterns -= globs.len
	mut positives := []WorkspaceInclude{}
	mut excluded := []PluginGlob{}
	for raw in globs {
		text, negative := workspace_pattern(raw)!
		glob := budget.compile(text)!
		if negative {
			excluded << glob
			continue
		}
		mut keep := 0
		for previous in excluded {
			if !budget.check(previous, text)! {
				excluded[keep] = previous
				keep++
			}
		}
		excluded.trim(keep)
		positives << WorkspaceInclude{text, glob}
	}
	mut kept := []PluginGlob{}
	for item in positives {
		if !budget.workspace_matches(excluded, item.text)! { kept << item.glob }
	}
	rules := WorkspaceRuleSet{ include: kept, exclude: excluded }
	budget.workspaces[key] = rules
	return rules
}

fn (mut budget ListingBudget) workspace_member(path string, globs []string) !bool {
	if !workspace_path(path) { return error(folder_listing_error) }
	rules := budget.workspace_rules(globs)!
	if !budget.workspace_matches(rules.include, path)! { return false }
	return !budget.workspace_matches(rules.exclude, path)!
}

// Only ancestors inside this repository are candidates. The nearest
// matching ancestor wins. A package never lists itself as its own parent.
fn (mut budget ListingBudget) install_top(dir string, workspaces map[string][]string) !string {
	if !workspace_path(dir) { return error(folder_listing_error) }
	mut above := dir
	for above != '.' {
		above = if above.contains('/') { above.all_before_last('/') } else { '.' }
		globs := workspaces[above] or { continue }
		path := if above == '.' { dir } else { dir[above.len + 1..] }
		if budget.workspace_member(path, globs)! { return above }
	}
	return dir
}

// Inputs are raw hex hashes of the original package.json bytes. Only a
// different install top adds a second manifest to the install identity.
fn package_hash(own string, above string) string {
	if above == '' { return own }
	return sha256.hexhash(own + ':' + above)
}
