module roomplugins

import encoding.utf8
import hashish.internal.storage
import os

const folder_input_error = 'Expected a readable, unlinked local plugin directory'
const folder_limit_error = 'Local plugin discovery exceeds the directory or candidate limit'
const folder_facet_error = 'Invalid or duplicate local plugin facet'
const folder_kinds = ['server', 'worker', 'web']
const folder_extensions = ['ts', 'tsx', 'js', 'mjs']

struct ObservedDirectory {
	stat  os.Stat
	names []string
}

// Each reader covers one layer of a single scan. Repeated literal or glob
// references share observed directories and package metadata for that scan only.
struct FolderReader {
	root  string
	path  string
	layer string
mut:
	remaining int = 16_384
	walked    map[string]ObservedDirectory
	dirs      map[string]string // directory name -> listing repository, empty for implicit children
	packages  map[string]PackageInput
	workspace_budget ListingBudget = ListingBudget{patterns: 256, alternatives: 512}
	files     map[string][]string
	budget    ListingBudget
}

fn folder_segment(name string) bool {
	return name !in ['', '.', '..'] && storage.windows_component(name)
		&& name.bytes().all(it.is_alnum() || it in [`.`, `_`, `-`])
}

fn folder_unchanged(before os.Stat, after os.Stat) bool {
	return before.dev == after.dev && before.inode == after.inode && before.nlink == after.nlink
		&& before.mode == after.mode && before.size == after.size && before.mtime == after.mtime
		&& before.ctime == after.ctime
}

fn (r FolderReader) info(relative string) !os.Stat {
	file := storage.local(r.root, relative) or { return error(folder_input_error) }
	return os.lstat(file) or { return error(folder_input_error) }
}

fn (mut r FolderReader) entries(relative string) ![]string {
	if observed := r.walked[relative] { return observed.names }
	if r.walked.len >= 1024 { return error(folder_limit_error) }
	before := r.info(relative)!
	if before.get_filetype() != .directory { return error(folder_input_error) }
	dir := storage.local(r.root, relative) or { return error(folder_input_error) }
	mut names := os.ls(dir) or { return error(folder_input_error) }
	if names.len > 1024 || names.len > r.remaining { return error(folder_limit_error) }
	r.remaining -= names.len
	// A mis-cased listing must never broaden discovery on a case-sensitive
	// volume or be accepted as a different policy on a case-insensitive one.
	for name in names {
		lower := name.to_lower_ascii()
		if lower in ['package.json', 'plugin.json', 'plugin.ts'] && lower != name {
			return error(folder_input_error)
		}
	}
	if !folder_unchanged(before, r.info(relative)!) { return error(folder_input_error) }
	names.sort()
	r.walked[relative] = ObservedDirectory{before, names}
	return names
}

fn (r FolderReader) metadata(relative string) (os.Stat, string) {
	// Only inspect the exact entry observed in this directory snapshot.
	dir := r.walked[relative.all_before_last('/')] or { return os.Stat{}, 'unreadable' }
	if relative.all_after_last('/') !in dir.names { return os.Stat{}, 'missing' }
	file := storage.local(r.root, relative) or { return os.Stat{}, 'outside' }
	st := os.lstat(file) or {
		return os.Stat{}, if os.is_not_exist(err) { 'missing' } else { 'unreadable' }
	}
	if st.get_filetype() != .regular || st.nlink != 1 { return os.Stat{}, 'not_a_file' }
	return st, ''
}

// Read only package listings and the two bounded selection documents.
// Retain neither a prefix nor any OS error text on failure.
fn (r FolderReader) selection_text(relative string) (string, string) {
	before, why := r.metadata(relative)
	if why != '' { return '', why }
	if before.size > plugin_file_bytes { return '', 'too_large' }
	text := storage.read_local_bounded(r.root, relative, plugin_file_bytes) or {
		return '', 'unreadable'
	}
	if text.len > plugin_file_bytes { return '', 'too_large' }
	after, problem := r.metadata(relative)
	if problem != '' || !folder_unchanged(before, after) || before.size != u64(text.len) {
		return '', 'unreadable'
	}
	if !utf8.validate_str(text) { return '', 'not_utf8' }
	// Chord parses package.json directly. Roam's TextDecoder strips a BOM.
	if relative.ends_with('/package.json') { return text, '' }
	return text.trim_string_left('\ufeff'), ''
}

fn (r FolderReader) has_document(relative string) bool {
	st, why := r.metadata(relative)
	return why == '' && st.size <= 1024 * 1024
}

// Facets are observed by name and file type only. A duplicate is ambiguous
// even across languages. Never fall through to src/ on an unsafe top facet.
fn (r FolderReader) facets(dir string, names []string) ![]string {
	mut found := []string{}
	for kind in folder_kinds {
		for ext in folder_extensions {
			file := kind + '.' + ext
			if file !in names { continue }
			_, why := r.metadata(dir + '/' + file)
			if why != '' || kind in found { return error(folder_facet_error) }
			found << kind
		}
	}
	return found
}

fn (mut r FolderReader) folder(name string, listing_root string) !Folder {
	dir := r.path + '/' + name
	before := r.info(dir)!
	names := r.entries(dir)!
	mut source := dir
	mut kinds := r.facets(dir, names)!
	if listing_root != '' && kinds.len == 0 { return error(folder_listing_error) }
	if kinds.len == 0 && 'src' in names {
		source += '/src'
		r.package_at(source)!
		kinds = r.facets(source, r.entries(source)!)!
	}
	repository := if listing_root == '' { dir } else { listing_root }
	provenance := r.package_of(source, repository)!
	manifest, manifest_problem := r.selection_text(dir + '/plugin.json')
	maker, maker_problem := r.selection_text(source + '/plugin.ts')
	readme := r.has_document(dir + '/README.md')
	changelog := r.has_document(dir + '/CHANGELOG.md')
	if !folder_unchanged(before, r.info(dir)!) { return error(folder_input_error) }
	return Folder{
		name:             name
		layer:            r.layer
		layout:           'folder'
		provenance:       provenance
		facets:           kinds
		manifest:         manifest
		manifest_problem: manifest_problem
		maker:            maker
		maker_problem:    maker_problem
		readme:           readme
		changelog:        changelog
	}
}

fn (mut r FolderReader) single_file(file string, st os.Stat) ! {
	if file.all_after_last('.') !in folder_extensions { return }
	stem := file.all_before_last('.')
	kind := stem.all_after_last('.')
	if !stem.contains('.') || kind !in folder_kinds { return }
	name := stem.all_before_last('.')
	if !folder_segment(name) || st.get_filetype() != .regular || st.nlink != 1
		|| kind in r.files[name] {
		return error(folder_facet_error)
	}
	r.files[name] << kind
}

// Only one scope level is special. An ordinary folder is a candidate even
// when broken so an invalid local copy cannot expose a lower-priority copy.
fn (mut r FolderReader) collect(scope string) ! {
	dir := if scope == '' { r.path } else { r.path + '/' + scope }
	for name in r.entries(dir)! {
		if name.starts_with('.') || name == 'node_modules' { continue }
		st := r.info(dir + '/' + name)!
		if st.get_filetype() == .directory {
			if scope == '' && name.starts_with('@') {
				if !folder_segment(name[1..]) { return error(folder_input_error) }
				r.collect(name)!
				continue
			}
			if !folder_segment(name) { return error(folder_input_error) }
			repo := if scope == '' { name } else { scope + '/' + name }
			if !r.listed_repository(repo)! { r.dirs[repo] = '' }
		} else if scope == '' {
			r.single_file(name, st)!
		}
		if r.dirs.len + r.files.len > 128 { return error(folder_limit_error) }
	}
}

fn read_folders(root string, path string, layer string) ![]Folder {
	if layer !in ['own', 'shared'] || root == '' || root.contains('\x00')
		|| !utf8.validate_str(root) || path.len !in 1 .. 1025 || !utf8.validate_str(path)
		|| path.split('/').len > 60 || !path.split('/').all(storage.windows_component(it)) {
		return error(folder_input_error)
	}
	base := os.abs_path(root)
	if os.is_link(base) || !os.is_dir(base) { return error(folder_input_error) }
	mut reader := FolderReader{ root: base, path: path, layer: layer }
	before := reader.info(path)!
	if !reader.listed_repository('')! { reader.collect('')! }
	reader.check_names()!
	mut results := []Folder{}
	for name, listing_root in reader.dirs {
		results << reader.folder(name, listing_root)!
	}
	for relative, observed in reader.walked {
		if !folder_unchanged(observed.stat, reader.info(relative)!) {
			return error(folder_input_error)
		}
	}
	for name, kinds in reader.files {
		results << Folder{
			name:             name
			layer:            layer
			layout:           'file'
			facets:           folder_kinds.filter(it in kinds)
			manifest_problem: 'missing'
			maker_problem:    'missing'
		}
	}
	if !folder_unchanged(before, reader.info(path)!) { return error(folder_input_error) }
	results.sort(a.name < b.name)
	return results
}
