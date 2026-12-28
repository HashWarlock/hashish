module roomplugins

// Resolved declarations are installer input. This layer never fetches a URL,
// reads a credential or executes a package. See docs/vroom/PI-LICENSE.
import crypto.sha256
import encoding.base32
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, render, str_field, unique_json_keys }
import hashish.internal.pluginorigin
import hashish.internal.storage
import json2
import os
import semver

const source_invalid = 'Invalid installed plugin registry'
const source_conflict = 'Plugin selection changed. Review installed sources again.'
const layer_names = ['none', 'app', 'file', 'admin']
const source_cases = ['dropped', 'current', 'exact_recovery', 'changed', 'unshadowed']
const source_actions = ['drop', 'stop', 'keep', 'adopt', 'install']

// Artifact is canonical JSON. Compare the whole object, including the
// transport, ref kind, ref name and commit, independently of the source key.
struct SourcePin {
	source   string
	request  string
	artifact string
}

struct Sources {
	layers []map[string]SourcePin
	allow  ?[]string
}

struct Effective {
	pin      SourcePin
	layer    int
	shadows  []string
	approval SourcePin
	admitted bool
}

fn source_object(text string, limit int) !map[string]json2.Any {
	if !discovery_json(text, limit, 10) { return error(source_invalid) }
	value := parse_json(text) or { return error(source_invalid) }
	if value !is map[string]json2.Any || !unique_json_keys(text, value) {
		return error(source_invalid)
	}
	return value.as_map()
}

fn source_file(root string, relative string, limit int) !string {
	file := storage.local(root, relative)!
	before := os.lstat(file)!
	if before.get_filetype() != .regular || before.nlink != 1 || before.size > u64(limit) {
		return error(source_invalid)
	}
	text := storage.read_local_bounded(root, relative, limit)!
	if u64(text.len) != before.size || !folder_unchanged(before, os.lstat(file)!) {
		return error(source_invalid)
	}
	return text
}

fn source_ref(text string) bool {
	return text.len in 1 .. 257 && !text.contains('..') && !text.ends_with('.lock')
		&& text.split('/').all(it != '' && it != '.')
		&& text.bytes().all(it.is_alnum() || it in [`-`, `.`, `_`, `/`, `+`])
}

fn source_pin(request string, artifact json2.Any) !SourcePin {
	if artifact !is map[string]json2.Any || request.len !in 5 .. 1025 {
		return error(source_invalid)
	}
	a := artifact.as_map()
	mut source := ''
	match str_field(a, 'kind') {
		'npm' {
			name := str_field(a, 'name')
			version := str_field(a, 'version')
			source = 'npm:' + name
			if a.len != 3 || name.len > 214 || version.len !in 1 .. 257
				|| !version.bytes().all(it.is_alnum() || it in [`.`, `-`, `+`])
				|| !(request == source || request.starts_with(source + '@')) {
				return error(source_invalid)
			}
			parsed := semver.from(version) or { return error(source_invalid) }
			if parsed.str() != version { return error(source_invalid) }
			if request != source {
				want := request[source.len + 1..]
				if want.len !in 1 .. 257 || !want.bytes().all(it.is_alnum() || it in [
					`.`,
					`-`,
					`_`,
					`^`,
					`~`,
					`+`,
					`*`,
				]) {
					return error(source_invalid)
				}
				if semver.is_valid_range(want) && !parsed.satisfies(want) {
					return error(source_invalid)
				}
			}
		}
		'git' {
			url := str_field(a, 'url')
			commit := str_field(a, 'commit')
			ref := field(a, 'ref')
			if a.len != 4 || ref !is map[string]json2.Any || !url.starts_with('https://')
				|| commit.len !in [40, 64] || !commit.bytes().all(it.is_hex_digit() && !it.is_capital()) {
				return error(source_invalid)
			}
			source = 'git:' + url[8..]
			fields := ref.as_map()
			kind := str_field(fields, 'kind')
			name := str_field(fields, 'name')
			bare := 'git:' + url
			match kind {
				'head' {
					if fields.len != 1 || request != bare { return error(source_invalid) }
				}
				'commit' {
					if fields.len != 1 || request != bare + '@' + commit {
						return error(source_invalid)
					}
				}
				'branch', 'tag' {
					prefix := if kind == 'branch' { 'heads/' } else { 'tags/' }
					if fields.len != 2 || !source_ref(name)
						|| request !in [bare + '@' + name, bare + '@' + prefix + name] {
						return error(source_invalid)
					}
				}
				else { return error(source_invalid) }
			}
		}
		else { return error(source_invalid) }
	}
	if !pluginorigin.admits(source, none, false) { return error(source_invalid) }
	return SourcePin{source, request, render(artifact, .canonical)}
}

fn source_declarations(text string) !Sources {
	obj := source_object(text, 65536)!
	if obj.keys().any(it !in ['app', 'file', 'admin', 'allow']) { return error(source_invalid) }
	mut allow := ?[]string(none)
	if 'allow' in obj {
		value := field(obj, 'allow')
		if value !is []json2.Any || value.as_array().len > 64 { return error(source_invalid) }
		mut rules := []string{}
		for item in value.as_array() {
			if item !is string || !pluginorigin.installed_pattern(item.str()) {
				return error(source_invalid)
			}
			rules << item.str()
		}
		allow = rules
	}
	mut layers := []map[string]SourcePin{len: 4}
	mut count := 0
	for layer in 1 .. 4 {
		if layer_names[layer] !in obj { continue }
		items := field(obj, layer_names[layer])
		if items !is []json2.Any { return error(source_invalid) }
		for entry in items.as_array() {
			count++
			if count > 64 || entry !is map[string]json2.Any { return error(source_invalid) }
			row := entry.as_map()
			pin := source_pin(str_field(row, 'request'), field(row, 'artifact'))!
			if row.len != 2 || pin.source in layers[layer] { return error(source_invalid) }
			layers[layer][pin.source] = pin
		}
	}
	return Sources{layers, allow}
}

fn (s Sources) effective(key string) Effective {
	layer := contracts.source_layer(key in s.layers[1], key in s.layers[2], key in s.layers[3])
	if layer == 0 { return Effective{} }
	mut shadows := []string{}
	for index := layer - 1; index > 0; index-- {
		if key in s.layers[index] { shadows << layer_names[index] }
	}
	return Effective{
		pin:      s.layers[layer][key]
		layer:    layer
		shadows:  shadows
		approval: s.layers[1][key] or { SourcePin{} }
		admitted: layer == 3 || pluginorigin.admits(key, s.allow, false)
	}
}

// Same portable repository name as Pi's symlinkName. The link itself is
// a private, transactional mapping on all platforms, including Windows.
fn source_repository(key string) string {
	mut slug := ''
	for ch in key.all_after(':').all_after_last('/').to_lower_ascii() {
		if ch.is_alnum() {
			slug += ch.ascii_str()
		} else if !slug.ends_with('-') {
			slug += '-'
		}
		if slug.len == 32 { break }
	}
	tag := base32.encode_to_string(sha256.sum256(key.bytes())).to_lower_ascii()[..13]
	return key.all_before(':') + '-' + slug.trim('-') + '-' + tag
}
