module roomplugins

// A read-only inventory for V test hosts. Keep checkout names distinct
// from the manifest names used to authorize an implementation. No source
// text or executable path is returned to the caller.
import encoding.utf8
import hashish.internal.contracts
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
	unresolved bool
}

// The fixture host declares extra directories under its trusted root.
// The checkout cannot extend its own read permissions via a manifest.
pub struct NativeDependency {
pub:
	folder string
	path   string
}

pub struct NativeCheckout {
	paths  map[string][]string
	stamps map[string]string
pub:
	facets []NativeFacet
	dependencies []NativeDependency
}

struct InputTree {
	digest string
	paths  []string
}

struct ModuleFiles {
	imports NativeImports
mut:
	spellings map[string]string
	references map[string][]string
	stamps map[string]string
	active []string
	budget int = 4 * 1024 * 1024
}

fn (mut files ModuleFiles) capture(r FolderReader, path string) !string {
	files.active << path
	if stamp := files.stamps[path] { return stamp }
	if files.stamps.len >= 512 { return error(folder_limit_error) }
	before, problem := r.metadata(path)
	if problem != '' || before.size > 65536 || before.size > u64(files.budget) {
		return error(folder_input_error)
	}
	body := storage.read_local_bounded(r.root, path, 65536) or { return error(folder_input_error) }
	after, why := r.metadata(path)
	if why != '' || !folder_unchanged(before, after) || u64(body.len) != before.size {
		return error(folder_input_error)
	}
	name := path.all_after_last('/').to_lower_ascii()
	text := name.ends_with('.v') || name in ['v.mod', 'v.sum', 'package.json', 'plugin.json']
	left := contracts.fixture_input_budget(files.stamps.len, files.budget, body.len, text,
		!text || utf8.validate_str(body))
	if left < 0 { return error(folder_input_error) }
	if files.imports.roots.len > 0 && name.ends_with('.v') {
		files.references[path] = source_imports(body)!
	}
	files.budget = left
	stamp := model.sha(body)
	files.stamps[path] = stamp
	return stamp
}

fn (mut files ModuleFiles) tree(mut r FolderReader, path string, common bool) !InputTree {
	files.active = []string{}
	stamp := files.module_stamp(mut r, path, common, 0)!
	return InputTree{stamp, files.active.clone()}
}

// Include nested modules and embedded assets even when an intermediate import was not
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
		if !folder_segment(file) || lower in seen || lower == '.git' || (lower in ['server.v', 'worker.v', 'web.v','v.mod','v.sum'] && file != lower) {
			return error(folder_facet_error)
		}
		seen[lower] = true
		source := lower.ends_with('.v') || lower in ['v.mod', 'v.sum', 'package.json', 'plugin.json']
		if source || r.info(child)!.get_filetype() != .directory {
			parts << file + '=' + files.capture(r, child)!
		} else {
			stamp := files.module_stamp(mut r, child, common, depth+1)!
			if stamp != model.sha('') { parts << file + '/=' + stamp }
		}
	}
	return model.sha(parts.join('\n'))
}

fn dependency_paths(path string, dirs map[string]string, dependencies []NativeDependency) !map[string][]string {
	if dependencies.len > 64 { return error(folder_limit_error) }
	mut paths := map[string][]string{}
	mut spellings := map[string]string{}
	for dep in dependencies {
		if dep.folder !in dirs || dep.path.len !in 1 .. 1025 { return error(folder_input_error) }
		parts := dep.path.split('/')
		key := dep.path.to_lower_ascii()
		scope := path.to_lower_ascii()
		if parts.len > 54 || !parts.all(folder_segment(it)) || '.git' in key.split('/')
			|| key == scope || key.starts_with(scope + '/') || scope.starts_with(key + '/')
			|| (key in spellings && spellings[key] != dep.path) || dep.path in paths[dep.folder] {
			return error(folder_input_error)
		}
		spellings[key] = dep.path
		paths[dep.folder] << dep.path
	}
	return paths
}

pub fn native_checkout(root string, path string, layout FacetLayout, dependencies []NativeDependency,
	imports NativeImports) !NativeCheckout {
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
	imports.validate(path, layout, r.dirs)!
	mut files := ModuleFiles{ imports: imports }
	mut resolved := []NativeDependency{}
	mut results := []NativeFacet{}
	mut taken := map[string]bool{}
	mut repositories := map[string]InputTree{}
	mut extra := map[string]InputTree{}
	mut recorded := map[string][]string{}
	paths := dependency_paths(path, r.dirs, dependencies)!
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
			repositories[repo] = files.tree(mut r, repo, repo != dir)!
		}
		shared := repositories[repo]
		own := if repo == dir { shared } else { files.tree(mut r, dir, false)! }
		mut inputs := shared.paths.clone()
		if repo != dir { inputs << own.paths }
		mut bindings := [shared.digest, own.digest]
		deps := files.dependencies(mut r, inputs, paths[folder], mut extra)!
		mut unresolved := false
		for dep in deps {
			resolved << NativeDependency{folder, dep}
			imported := extra[dep] or {
				bindings << dep + '=missing'
				unresolved = true
				continue
			}
			if imported.paths.len == 0 && dep !in paths[folder] { unresolved = true }
			bindings << dep + '=' + imported.digest
			inputs << imported.paths
		}
		recorded[folder] = inputs
		// Keep the metadata that was validated and the bytes being bound
		// consistent, including a manifest rewritten during discovery.
		if files.stamps[dir + '/plugin.json'] !in [model.sha(body), model.sha('\ufeff' + body)] {
			return error(folder_input_error)
		}
		before := results.len
		for kind in folder_kinds {
			if kind + '.v' !in names { continue }
			stamp := model.sha([layout.str(), relative, folder, manifest.name, kind, bindings.join('\n')].join('\n'))
			results << NativeFacet{folder, relative, manifest.name, kind, stamp, manifest.default_on, unresolved}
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
	return NativeCheckout{recorded, files.stamps, results, resolved}
}

// Return a copy of the reviewed inputs, never an instruction to compile
// from the live directory. Only this facet's recorded paths may be read.
pub fn (checkout NativeCheckout) build_inputs(root string, input NativeFacet) !map[string]string {
	if !contracts.fixture_import_ready(input in checkout.facets, input.unresolved) {
		return error(folder_input_error)
	}
	mut sources := map[string]string{}
	for file in checkout.paths[input.folder] {
		if file in sources { continue }
		body := storage.read_local_bounded(root, file, 65536) or { return error(folder_input_error) }
		if body.len > 65536 || model.sha(body) != checkout.stamps[file] {
			return error(folder_input_error)
		}
		sources[file] = body
	}
	return sources
}

// Read only recorded files. New entries are handled by full discovery
// before reuse. A missing file must still be reportable after a failed scan.
pub fn (checkout NativeCheckout) changed_inputs(root string, folders []string) []string {
	mut kept := map[string]bool{}
	for folder in folders {
		for file in checkout.paths[folder] { kept[file] = true }
	}
	mut changed := []string{}
	for file in kept.keys().sorted() {
		installed := 'node_modules' in file.all_before_last('/').split('/')
		mut digest := ''
		if !installed {
			if body := storage.read_local_bounded(root, file, 65536) {
				if body.len <= 65536 { digest = model.sha(body) }
			}
		}
		if contracts.fixture_input_changed(installed, digest != '', digest == checkout.stamps[file]) {
			changed << file
		}
	}
	return changed
}
