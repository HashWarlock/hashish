module roomplugins

// Compare an author's staged install without invoking package scripts.
// See the pinned AcceptedInstalls and docs/vroom/PI-LICENSE.
import crypto.sha256
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, unique_json_keys }
import hashish.internal.storage
import json2
import os

const dependency_fields = ['dependencies', 'devDependencies', 'optionalDependencies', 'peerDependencies']
const install_limit = contracts.portable_max_bytes
const install_refused = 'Private Vroom folder installation unavailable'

struct InstallDocument {
	present bool
	parsed  bool
	value   json2.Any = json2.null
	digest  string
}

struct InstallReader {
	root  string
	layer string
mut:
	remaining int = 16 * 1024 * 1024
	docs      map[string]InstallDocument
}

// Only ENOENT counts as absent. A link, short read, invalid UTF-8,
// duplicate JSON member or file under repair cannot imply a missing lock.
fn (mut r InstallReader) read(relative string, limit int) !InstallDocument {
	if doc := r.docs[relative] { return doc }
	if r.docs.len >= 4096 { return error(install_refused) }
	path := storage.local(r.root, r.layer + '/' + relative) or { return error(install_refused) }
	info := os.lstat(path) or {
		if !os.is_not_exist(err) { return error(install_refused) }
		r.docs[relative] = InstallDocument{}
		return InstallDocument{}
	}
	if info.get_filetype() != .regular || info.nlink != 1 || info.size > u64(r.remaining) {
		return error(install_refused)
	}
	if info.size > u64(limit) { return error(install_refused) }
	file := r.layer + '/' + relative
	text := if relative.all_after_last('/') == 'package-lock.json' {
		storage.read_package_lock(r.root, file) or { return error(install_refused) }
	} else {
		storage.read_local_bounded(r.root, file, limit) or { return error(install_refused) }
	}
	after := os.lstat(path) or { return error(install_refused) }
	if text.len > r.remaining || u64(text.len) != info.size || !folder_unchanged(info, after) {
		return error(install_refused)
	}
	r.remaining -= text.len
	digest := sha256.hexhash(text)
	mut doc := InstallDocument{ present: true, digest: digest }
	if discovery_json(text, limit, 64) {
		if value := parse_json(text) {
			if unique_json_keys(text, value) {
				doc = InstallDocument{ present: true, parsed: true, value: value, digest: digest }
			}
		}
	}
	r.docs[relative] = doc
	return doc
}

fn install_path(dir string, file string) string {
	return if dir == '.' { file } else { dir + '/' + file }
}

fn dependency_name(name string) bool {
	if name.len !in 1 .. 215 { return false }
	parts := name.split('/')
	if name.starts_with('@') {
		return parts.len == 2 && folder_segment(parts[0][1..]) && folder_segment(parts[1])
	}
	return parts.len == 1 && folder_segment(name)
}

struct InstalledVersion {
	present bool
	value   string
}

// Node looks in the nearest package directory first. Never walk above
// the operator-selected layer, even when the folder has no node_modules.
fn (mut r InstallReader) version(dir string, name string) !InstalledVersion {
	if !dependency_name(name) { return error(install_refused) }
	mut at := dir
	for {
		doc := r.read(install_path(at, 'node_modules/' + name + '/package.json'), 65536)!
		if doc.present {
			if doc.parsed && doc.value is map[string]json2.Any {
				v := field(doc.value.as_map(), 'version')
				if v is string {
					if v.len > 256 || v.bytes().any(it < 32 || it == 127) {
						return error(install_refused)
					}
					return InstalledVersion{true, v}
				}
			}
			return InstalledVersion{}
		}
		if at == '.' { break }
		at = if at.contains('/') { at.all_before_last('/') } else { '.' }
	}
	return InstalledVersion{}
}

fn ranges(entry json2.Any, key string) map[string]json2.Any {
	if entry is map[string]json2.Any {
		v := field(entry, key)
		if v is map[string]json2.Any { return v }
		if v is []json2.Any {
			mut entries := map[string]json2.Any{}
			for i, item in v { entries[i.str()] = item }
			return entries
		}
	}
	return map[string]json2.Any{}
}

// Do not compare serialized objects. Order and absent empty fields are
// irrelevant. Nested objects cannot be equal by JS reference identity.
fn same_dependencies(manifest json2.Any, locked json2.Any) bool {
	for key in dependency_fields {
		written := ranges(manifest, key)
		recorded := ranges(locked, key)
		if written.len != recorded.len { return false }
		for name, value in written {
			other := recorded[name] or { return false }
			if value is map[string]json2.Any || value is []json2.Any || value != other {
				return false
			}
		}
	}
	return true
}

fn (mut r InstallReader) locked(top string, dirs []string) !bool {
	record := r.read(install_path(top, 'package-lock.json'), install_limit)!
	if !record.parsed || record.value !is map[string]json2.Any || 'packages' !in record.value.as_map() {
		return contracts.install_lock(record.present, record.parsed, false, false, false)
	}
	table := field(record.value.as_map(), 'packages')
	if table !is map[string]json2.Any {
		return contracts.install_lock(true, true, true, false, false)
	}
	mut ok := true
	for dir in dirs {
		manifest := r.read(install_path(dir, 'package.json'), plugin_file_bytes)!
		key := if dir == top {
			''
		} else if top == '.' {
			dir
		} else {
			within_package(dir, top)
		}
		ok = contracts.install_evidence(ok, manifest.parsed,
			same_dependencies(manifest.value, field(table, key)))
	}
	return contracts.install_lock(true, true, true, true, ok)
}

struct InstallMember {
	name      string
	folder    string
	dir       string
	top       string
	digest    string
	versions  map[string]InstalledVersion
	externals []string
}

fn (mut r InstallReader) member(name string, f Folder) !InstallMember {
	pkg := f.provenance
	if pkg.digest == '' { return InstallMember{ name: name, folder: f.name } }
	own := r.read(install_path(pkg.dir, 'package.json'), plugin_file_bytes)!
	mut above := ''
	if pkg.dir != pkg.top {
		parent := r.read(install_path(pkg.top, 'package.json'), plugin_file_bytes)!
		if !parent.parsed { return error(install_refused) }
		above = parent.digest
	}
	if !own.parsed || own.value !is map[string]json2.Any
		|| 'sha256:' + package_hash(own.digest, above) != pkg.digest {
		return error(install_refused)
	}
	mut names := ranges(own.value, 'dependencies').keys()
	mut externals := []string{}
	chord := field(own.value.as_map(), 'chord')
	if chord is map[string]json2.Any {
		entries := field(chord, 'external')
		if entries is []json2.Any {
			for item in entries {
				if item !is string { return error(install_refused) }
				externals << item
				if item !in names { names << item }
			}
		}
	}
	if names.len > 256 || externals.len > 256 { return error(install_refused) }
	mut versions := map[string]InstalledVersion{}
	for dep in names {
		versions[dep] = r.version(pkg.dir, dep)!
	}
	return InstallMember{
		name:      name
		folder:    f.name
		dir:       pkg.dir
		top:       pkg.top
		digest:    pkg.digest
		versions:  versions
		externals: externals
	}
}
