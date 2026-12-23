module roomplugins

import crypto.sha256
import hashish.internal.model { field, parse_json, unique_json_keys }
import json2

// Keep package data local to this scan. Neither dependency names nor the
// contents of overrides, scripts and registry settings belong in a report.
struct PackageInput {
	digest       string
	listing      []string
	workspaces   []string
	dependencies int
	external     int
}

struct PackageProvenance {
	dir          string
	top          string
	digest       string
	dependencies int
	external     int
}

fn workspace_globs(input json2.Any) ![]string {
	entries := if input is map[string]json2.Any { field(input, 'packages') } else { input }
	if entries !is []json2.Any { return []string{} }
	if entries.len > 64 { return error(folder_limit_error) }
	mut globs := []string{}
	for item in entries {
		if item is string { globs << item }
	}
	return globs
}

// Chord counts Object.keys for objects and arrays, including array indices.
// json2.as_map() wraps scalar values in a one-element map.
fn dependency_count(value json2.Any) int {
	match value {
		map[string]json2.Any { return value.len }
		[]json2.Any { return value.len }
		else { return 0 }
	}
}

// Chord accepts absent and null external lists. Only the nearest package
// supplies dependencies, so defer an invalid external list until selection.
fn external_count(value json2.Any) int {
	if value is json2.Null { return 0 }
	if value !is []json2.Any { return -1 }
	for entry in value {
		if entry !is string { return -1 }
	}
	return value.len
}

fn (mut r FolderReader) package_at(dir string) !PackageInput {
	if cached := r.packages[dir] { return cached }
	if 'package.json' !in r.entries(dir)! {
		r.packages[dir] = PackageInput{}
		return PackageInput{}
	}
	text, problem := r.selection_text(dir + '/package.json')
	if problem != '' || !discovery_json(text, plugin_file_bytes, 64) {
		return error(folder_listing_error)
	}
	value := parse_json(text) or { return error(folder_listing_error) }
	if value !is map[string]json2.Any || !unique_json_keys(text, value) {
		return error(folder_listing_error)
	}
	fields := value.as_map()
	info := PackageInput{
		digest:       sha256.hexhash(text)
		listing:      plugin_listing(fields)!
		workspaces:   workspace_globs(field(fields, 'workspaces'))!
		dependencies: dependency_count(field(fields, 'dependencies'))
		external:     external_count(field(field(fields, 'chord').as_map(), 'external'))
	}
	r.packages[dir] = info
	return info
}

fn within_package(path string, base string) string {
	return if path == base { '.' } else { path[base.len + 1..] }
}

// Begin beside the selected facet. Every ancestor up to the listing's
// root is in the same local repository. Never consider a package above
// that boundary, including the enclosing layer of a scoped repository.
fn (mut r FolderReader) package_of(source string, repository string) !PackageProvenance {
	if (source != repository && !source.starts_with(repository + '/'))
		|| (repository != r.path && !repository.starts_with(r.path + '/')) {
		return error(folder_listing_error)
	}
	mut dir := source
	mut own := PackageInput{}
	mut nearest := ''
	mut workspaces := map[string][]string{}
	for {
		input := r.package_at(dir)!
		if nearest == '' && input.digest != '' {
			if input.external < 0 { return error(folder_listing_error) }
			nearest = dir
			own = input
		} else if nearest != '' && input.workspaces.len > 0 {
			workspaces[within_package(dir, repository)] = input.workspaces
		}
		if dir == repository { break }
		dir = dir.all_before_last('/')
	}
	if nearest == '' { return PackageProvenance{} }
	member := within_package(nearest, repository)
	root := if workspaces.len > 0 {
		r.workspace_budget.install_top(member, workspaces)!
	} else {
		member
	}
	top := if root == '.' { repository } else { repository + '/' + root }
	mut above := ''
	if top != nearest {
		if root !in workspaces { return error(folder_listing_error) }
		above = r.packages[top].digest
		if above == '' { return error(folder_listing_error) }
	}
	return PackageProvenance{
		dir:          within_package(nearest, r.path)
		top:          within_package(top, r.path)
		digest:       'sha256:' + package_hash(own.digest, above)
		dependencies: own.dependencies
		external:     own.external
	}
}
