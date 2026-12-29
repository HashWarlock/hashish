module roomplugins

// A read-only inventory for V test hosts. Keep checkout names distinct
// from the manifest names used to authorize an implementation. No source
// text or executable path is returned to the caller.
import encoding.utf8
import hashish.internal.model
import hashish.internal.storage
import os

pub enum FacetLayout {
	plugins
	builtins
	standalone
}

pub struct NativeFacet {
pub:
	folder     string
	repository string
	name       string
	kind       string
	digest     string
	enabled    bool
}

struct ModuleFiles {
mut:
	stamps map[string]string
	budget int = 4 * 1024 * 1024
}

fn (mut files ModuleFiles) capture(r FolderReader, path string) !string {
	if stamp := files.stamps[path] { return stamp }
	if files.stamps.len >= 512 { return error(folder_limit_error) }
	before, problem := r.metadata(path)
	if problem != '' || before.size > 65536 || before.size > u64(files.budget) {
		return error(folder_input_error)
	}
	body := storage.read_local_bounded(r.root, path, 65536) or { return error(folder_input_error) }
	after, why := r.metadata(path)
	if why != '' || !folder_unchanged(before, after) || u64(body.len) != before.size
		|| !utf8.validate_str(body) {
		return error(folder_input_error)
	}
	files.budget -= body.len
	stamp := model.sha(body)
	files.stamps[path] = stamp
	return stamp
}

// Include nested V modules even when an intermediate import was not
// edited. A repository's shared stamp excludes the separately registered
// plugin subtrees. A nested directory cannot opt itself out by adding its
// own plugin.json. Only the checked repository listing partitions scope.
fn (mut files ModuleFiles) module_stamp(mut r FolderReader, path string, common bool, depth int) !string {
	if depth > 32 || path.len > 2048 { return error(folder_limit_error) }
	mut parts := []string{}
	mut seen := map[string]bool{}
	for file in r.entries(path)! {
		lower := file.to_lower_ascii()
		child := path + '/' + file
		if file == '.git' { continue }
		if common && child.trim_string_left(r.path + '/') in r.dirs { continue }
		source := lower.ends_with('.v') || lower in ['v.mod','v.sum','package.json','plugin.json']
		if !source && r.info(child)!.get_filetype() != .directory { continue }
		if !folder_segment(file) || lower in seen || (lower in ['server.v', 'worker.v', 'web.v','v.mod','v.sum'] && file != lower) {
			return error(folder_facet_error)
		}
		seen[lower] = true
		if source {
			parts << file + '=' + files.capture(r, child)!
		} else {
			stamp := files.module_stamp(mut r, child, common, depth+1)!
			if stamp != model.sha('') { parts << file + '/=' + stamp }
		}
	}
	return model.sha(parts.join('\n'))
}

pub fn native_facets(root string, path string, layout FacetLayout) ![]NativeFacet {
	parts := path.split('/')
	if root == '' || root.contains('\x00') || !utf8.validate_str(root)
		|| path.len !in 1 .. 1025 || parts.len > 54 || !parts.all(folder_segment(it)) {
		return error(folder_input_error)
	}
	base := os.abs_path(root)
	if os.is_link(base) || !os.is_dir(base) { return error(folder_input_error) }
	mut r := FolderReader{ root: base, path: path, layer: 'own' }
	single := layout == .standalone
	if single {
		r.package_at(path)!
		r.dirs[parts.last()] = path
	} else if !r.listed_repository('')! {
		r.collect('')!
	}
	r.check_names()!
	if r.files.len != 0 || r.dirs.len > 64 { return error(folder_facet_error) }
	mut files := ModuleFiles{}
	mut results := []NativeFacet{}
	mut taken := map[string]bool{}
	mut repositories := map[string]string{}
	for folder in r.dirs.keys().sorted() {
		dir := if single { path } else { path + '/' + folder }
		listing := r.dirs[folder]
		repo := if listing == '' { dir } else { listing }
		relative := if repo == path { parts.last() } else { repo.trim_string_left(path + '/') }
		names := r.entries(dir)!
		body, problem := r.selection_text(dir + '/plugin.json')
		manifest := read_manifest(body, layout == .builtins)
		if problem != '' || manifest.problem != '' || manifest.name in taken
			|| (layout != .builtins && reserved_name(manifest.name)) {
			return error(folder_facet_error)
		}
		taken[manifest.name] = true
		// An ambiguous implementation cannot claim a fallback language.
		if r.facets(dir, names)!.len > 0 { return error(folder_facet_error) }
		r.package_at(dir)!
		if repo !in repositories {
			repositories[repo] = files.module_stamp(mut r, repo, repo != dir, 0)!
		}
		shared := repositories[repo]
		own := if repo == dir { shared } else { files.module_stamp(mut r, dir, false, 0)! }
		// Keep the metadata that was validated and the bytes being bound
		// consistent, including a manifest rewritten during discovery.
		if files.stamps[dir + '/plugin.json'] !in [model.sha(body), model.sha('\ufeff' + body)] {
			return error(folder_input_error)
		}
		before := results.len
		for kind in folder_kinds {
			if kind + '.v' !in names { continue }
			stamp := model.sha([layout.str(), relative, folder, manifest.name, kind, shared, own].join('\n'))
			results << NativeFacet{folder, relative, manifest.name, kind, stamp, manifest.default_on}
		}
		if before == results.len { return error(folder_facet_error) }
	}
	for dir, package in r.packages {
		if package.digest != '' && files.capture(r, dir + '/package.json')! != 'sha256:' + package.digest {
			return error(folder_input_error)
		}
	}
	for relative, observed in r.walked {
		if !folder_unchanged(observed.stat, r.info(relative)!) { return error(folder_input_error) }
	}
	return results
}
